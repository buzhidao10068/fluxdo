import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/models/nodeloc_account_settings.dart';
import 'package:fluxdo/pages/nodeloc_account_page.dart';
import 'package:fluxdo/providers/theme_provider.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_auth_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/storage/secret_store.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/nodeloc/nodeloc_account_test.dart' show AccountFixture;
import '../services/nodeloc/nodeloc_me_profile_test.dart'
    show MeAdapter, meReply;

void main() {
  late NodeLocSession session;
  late NodeLocAuthController auth;
  late AccountFixture fixture;
  late MeAdapter adapter;

  setUp(() {
    fixture = AccountFixture();
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 42, bearerToken: 'widget-account-token');
  });

  tearDown(() {
    auth.dispose();
    session.dispose();
  });

  Future<void> open(WidgetTester tester, {bool reauth = false}) async {
    adapter = MeAdapter((r) async {
      if (reauth && r.method == 'DELETE') {
        return meReply({
          'error': {'code': 'reauth_required'},
        }, status: 403);
      }
      return fixture.respond(r);
    });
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
    LocaleSettings.setLocale(AppLocale.zh);
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
        child: TranslationProvider(
          child: MaterialApp(
            locale: const Locale('zh'),
            supportedLocales: AppLocaleUtils.supportedLocales,
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: NodeLocAccountPage(auth: auth),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(
    WidgetTester tester,
    String label, {
    bool settle = true,
  }) async {
    await tester.ensureVisible(find.text(label));
    await tester.pump();
    await tester.tap(find.text(label));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }
  }

  testWidgets('私信三选项保存策略并回显', (tester) async {
    await open(tester);
    await tap(tester, '隐私与显示偏好');
    for (final option in {
      '不允许': 'nobody',
      '我关注的人': 'following',
      '所有人': 'everyone',
    }.entries) {
      await tester.tap(find.byKey(const ValueKey('message_policy')));
      await tester.pumpAndSettle();
      await tap(tester, option.key);
      final tile = tester.widget<ListTile>(
        find.byKey(const ValueKey('message_policy')),
      );
      expect((tile.subtitle! as Text).data, option.key);
      final put = adapter.requests.lastWhere((r) => r.method == 'PUT');
      expect(jsonDecode(put.data as String), {'message_policy': option.value});
    }
  });

  testWidgets('未知私信策略隐藏编辑入口', (tester) async {
    (fixture.settings['settings'] as Map)['message_policy'] = 'future_policy';
    await open(tester);
    await tap(tester, '隐私与显示偏好');
    expect(find.byKey(const ValueKey('message_policy')), findsNothing);
  });

  testWidgets('只显示服务端支持的开关，点击后保存并回显', (tester) async {
    await open(tester);
    await tap(tester, '隐私与显示偏好');
    final toggle = find.byKey(
      const ValueKey(NodeLocBooleanPreference.showOnline),
    );
    expect(tester.widget<M3eSwitchListTile>(toggle).value, isFalse);
    expect(
      find.byKey(const ValueKey(NodeLocBooleanPreference.showAdult)),
      findsNothing,
    );
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<M3eSwitchListTile>(toggle).value, isTrue);
    final put = adapter.requests.singleWhere((r) => r.method == 'PUT');
    expect(jsonDecode(put.data as String), {'show_online': true});
    expect(tester.takeException(), isNull);
  });

  testWidgets('只允许撤销其他会话，确认后可取消重新验证', (tester) async {
    await open(tester, reauth: true);
    await tap(tester, '登录设备');
    expect(find.text('撤销'), findsOneWidget);
    await tap(tester, '撤销其他会话');
    await tap(tester, '确定', settle: false);
    expect(find.text('重新验证身份'), findsOneWidget);
    expect(
      tester
          .widgetList<TextField>(find.byType(TextField))
          .every((field) => field.obscureText),
      isTrue,
    );
    await tap(tester, '取消');
    expect(adapter.requests.where((r) => r.method != 'GET'), hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('切换账号关闭验证框并清除旧资料和输入', (tester) async {
    await open(tester, reauth: true);
    await tap(tester, '登录设备');
    await tap(tester, '撤销其他会话');
    await tap(tester, '确定', settle: false);
    await tester.enterText(find.byType(TextField).first, 'private-input');
    session.setAccount(userId: 43, bearerToken: 'next-widget-account-token');
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Fixture device 1'), findsNothing);
    expect(adapter.requests.where((r) => r.method != 'GET'), hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('切到后台清除已显示的密钥并阻止重复设置', (tester) async {
    await open(tester);
    await tap(tester, '双重验证');
    await tap(tester, '设置两步验证');
    expect(find.text('FIXTUREKEY'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    expect(find.text('FIXTUREKEY'), findsNothing);
    expect(find.text('设置两步验证'), findsNothing);
    final enable = tester.widget<TextButton>(
      find.widgetWithText(TextButton, '验证并启用'),
    );
    expect(enable.onPressed, isNotNull);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('匿名进入不请求账号数据且不显示编辑控件', (tester) async {
    session.setAnonymous();
    await open(tester);
    expect(adapter.requests, isEmpty);
    expect(find.byType(M3eSwitchListTile), findsNothing);
    expect(find.text('设置两步验证'), findsNothing);
  });
}
