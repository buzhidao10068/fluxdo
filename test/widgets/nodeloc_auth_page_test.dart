import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/pages/nodeloc_auth_page.dart';
import 'package:fluxdo/providers/theme_provider.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_auth_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_app_login.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/storage/secret_store.dart';

import '../services/nodeloc/nodeloc_auth_test.dart'
    show AuthAdapter, authReply, captchaReply, loginReply;

void main() {
  late NodeLocSession session;
  late AuthAdapter adapter;
  late NodeLocAuthController auth;
  late SharedPreferences preferences;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    LocaleSettings.setLocale(AppLocale.zh);
    session = NodeLocSession(NodeLocSiteConfig.production);
    adapter = AuthAdapter(
      (request) => authReply(
        request.uri.path.endsWith('/captcha') ? captchaReply : loginReply,
      ),
    );
    auth = NodeLocAuthController(
      session: session,
      store: InMemorySecretStore(),
      createTransport: (session, language) => NodeLocApiTransport(
        session: session,
        acceptLanguage: language,
        adapter: adapter,
      ),
      clearCache: (_) async {},
    );
  });
  tearDown(() {
    auth.dispose();
    session.dispose();
  });

  Future<void> show(
    WidgetTester tester, {
    required Future<String?> Function() solve,
    bool enterCredentials = true,
    Future<Uri?> Function(NodeLocAppLoginAttempt)? openWindow,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
        child: TranslationProvider(
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            supportedLocales: AppLocaleUtils.supportedLocales,
            home: NodeLocAuthPage(
              auth: auth,
              solveCaptcha: (_) => solve(),
              openLoginWindow: openWindow,
            ),
          ),
        ),
      ),
    );
    if (enterCredentials) {
      await tester.enterText(find.byType(TextField).at(0), 'alice');
      await tester.enterText(find.byType(TextField).at(1), 'test-password');
    }
    await tester.pump();
  }

  testWidgets('网页登录无需填写密码，兑换成功显示账号', (tester) async {
    await show(
      tester,
      solve: () async => null,
      enterCredentials: false,
      openWindow: (_) async => Uri.parse('nodeloc://auth?code=web-code'),
    );
    await tester.ensureVisible(find.byType(OutlinedButton));
    await tester.tap(find.byType(OutlinedButton));
    await tester.pumpAndSettle();
    expect(find.text('alice'), findsOneWidget);
    expect(find.text('编辑资料'), findsOneWidget);
    expect(find.text('我的收藏'), findsOneWidget);
    expect(find.text('浏览历史'), findsOneWidget);
    expect(adapter.requests.single.uri.path, '/api/v1/auth/app/exchange');
    adapter.respond = (_) => authReply({'items': []});
    await tester.tap(find.text('浏览历史'));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.uri.path, '/api/v1/history');
    expect(find.text('暂无浏览历史'), findsOneWidget);
  });

  testWidgets('取消网页登录保持表单可用且不发出请求', (tester) async {
    await show(tester, solve: () async => null, openWindow: (_) async => null);
    await tester.ensureVisible(find.byType(OutlinedButton));
    await tester.tap(find.byType(OutlinedButton));
    await tester.pumpAndSettle();
    expect(adapter.requests, isEmpty);
    expect(find.text('编辑资料'), findsNothing);
    expect(find.text('我的收藏'), findsNothing);
    expect(find.text('浏览历史'), findsNothing);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
  });

  testWidgets('错误回调显示可重新发起的提示，不显示授权码', (tester) async {
    await show(
      tester,
      solve: () async => null,
      openWindow: (_) async =>
          Uri.parse('nodeloc://auth?code=private-code&state=wrong'),
    );
    await tester.ensureVisible(find.byType(OutlinedButton));
    await tester.tap(find.byType(OutlinedButton));
    await tester.pumpAndSettle();
    expect(adapter.requests, isEmpty);
    expect(find.text('网页登录未完成或已过期，请关闭窗口后重新发起登录。'), findsOneWidget);
    expect(find.textContaining('private-code'), findsNothing);
  });

  testWidgets('损坏记录提示可清除，清理后表单可完成登录', (tester) async {
    await auth.store.write(auth.credentialKey, 'invalid-json');
    await auth.restore('zh');
    await show(tester, solve: () async => 'challenge', enterCredentials: false);
    expect(find.text('保存的登录记录已损坏，请清除后重新登录。'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('清除记录并重新登录'));
    await tester.pumpAndSettle();
    expect(await auth.store.read(auth.credentialKey), 'invalid-json');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(await auth.store.read(auth.credentialKey), isNull);
    await tester.enterText(find.byType(TextField).at(0), 'alice');
    await tester.enterText(find.byType(TextField).at(1), 'test-password');
    await tester.pump();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(auth.user?.id, 42);
    expect(find.text('alice'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('离线恢复默认保留凭据，取消清理不变，确认后开放登录', (tester) async {
    await auth.store.write(
      auth.credentialKey,
      jsonEncode({'id': 42, 'token': 'saved-token'}),
    );
    adapter.respond = (_) => throw StateError('离线');
    await tester.runAsync(() => auth.restore('zh'));
    await show(tester, solve: () async => null, enterCredentials: false);
    expect(find.text('清除记录并重新登录'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(await auth.store.read(auth.credentialKey), isNotNull);
    await tester.tap(find.text('清除记录并重新登录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(await auth.store.read(auth.credentialKey), isNotNull);
    expect(auth.recoveryPending, isTrue);
    await tester.tap(find.text('清除记录并重新登录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(await auth.store.read(auth.credentialKey), isNull);
    expect(find.byType(TextField), findsNWidgets(2));
    expect(adapter.requests, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('每次登录先获取新验证码，二步验证保留前导零', (tester) async {
    var challenges = 0;
    var attempts = 0;
    adapter.respond = (request) {
      if (request.uri.path.endsWith('/captcha')) return authReply(captchaReply);
      attempts++;
      return attempts == 1
          ? authReply({
              'error': {'code': 'second_factor_required'},
            }, 401)
          : authReply(loginReply);
    };
    await show(tester, solve: () async => 'challenge-${++challenges}');
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNWidgets(3));
    await tester.enterText(find.byType(TextField).at(2), '001234');
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(challenges, 2);
    final payload = jsonDecode(adapter.requests.last.data as String) as Map;
    expect(payload['code'], '001234');
    expect(payload['captcha'], 'challenge-2');
    expect(auth.user?.id, 42);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('alice'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('取消验证码不发送登录请求，小屏大字号可显示表单', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await show(tester, solve: () async => null);
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(adapter.requests.single.uri.path, '/api/v1/auth/captcha');
    expect(auth.user, isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('无效验证码再次挑战，凭据错误仍可修改后重试', (tester) async {
    var challenges = 0;
    var code = 'captcha_invalid';
    adapter.respond = (request) => request.uri.path.endsWith('/captcha')
        ? authReply(captchaReply)
        : authReply({
            'error': {'code': code},
          }, 422);
    await show(tester, solve: () async => 'challenge-${++challenges}');
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    code = 'invalid_credentials';
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(challenges, 2);
    expect(auth.user, isNull);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
