import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/pages/nodeloc_me_page.dart';
import 'package:fluxdo/providers/theme_provider.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_auth_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/storage/secret_store.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/nodeloc/nodeloc_me_profile_test.dart'
    show MeAdapter, meReply, meUser;

void main() {
  late NodeLocSession session;
  late NodeLocAuthController auth;
  late MeAdapter adapter;
  late Map<String, dynamic> stored;

  setUp(() {
    stored = meUser();
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 42, bearerToken: 'fixture-token');
  });

  tearDown(() {
    auth.dispose();
    session.dispose();
  });

  Future<void> open(
    WidgetTester tester, {
    Future<ResponseBody> Function(RequestOptions)? respond,
    bool pushPage = false,
  }) async {
    adapter = MeAdapter(
      respond ??
          (request) async {
            if (request.method == 'PUT') {
              final body =
                  jsonDecode(request.data as String) as Map<String, dynamic>;
              stored.addAll(body);
              stored['bio_raw'] = body['bio'];
              return meReply({
                'user': {'id': 42, 'username': 'alice'},
              });
            }
            return meReply({'user': stored});
          },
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
            home: pushPage
                ? Builder(
                    builder: (context) => Scaffold(
                      body: TextButton(
                        onPressed: () => Navigator.of(context).push(
                          InteractionPageRoute<void>(
                            builder: (_) => NodeLocMePage(auth: auth),
                          ),
                        ),
                        child: const Text('打开资料'),
                      ),
                    ),
                  )
                : NodeLocMePage(auth: auth),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (pushPage) {
      await tester.tap(find.text('打开资料'));
      await tester.pumpAndSettle();
    }
  }

  testWidgets('预填本人资料并保存单字段，其余字段保持原值', (tester) async {
    await open(tester);
    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('原来的简介\n第二行'), findsOneWidget);
    expect(find.text('https://example.com'), findsOneWidget);
    expect(find.text('杭州'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '新名称');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final put = adapter.requests.singleWhere((r) => r.method == 'PUT');
    expect(jsonDecode(put.data as String), {
      'name': '新名称',
      'bio': '原来的简介\n第二行',
      'website': 'https://example.com',
      'location': '杭州',
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('422 显示错误且不丢弃编辑内容', (tester) async {
    await open(
      tester,
      respond: (request) async => request.method == 'PUT'
          ? meReply({
              'error': {
                'code': 'invalid',
                'fields': {'name': '名称不可用'},
              },
            }, status: 422)
          : meReply({'user': stored}),
    );
    await tester.enterText(find.byType(TextField).first, '我的草稿');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('我的草稿'), findsOneWidget);
    expect(find.text('名称不可用'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('切换账号立即清除旧账号资料和输入', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField).first, '旧账号草稿');
    session.setAccount(userId: 43, bearerToken: 'another-token');
    await tester.pumpAndSettle();
    expect(find.text('旧账号草稿'), findsNothing);
    expect(find.text('https://example.com'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(adapter.requests, hasLength(1));
  });

  testWidgets('匿名访问不出现表单也不发请求', (tester) async {
    session.setAnonymous();
    await open(tester);
    expect(find.byType(TextField), findsNothing);
    expect(adapter.requests, isEmpty);
  });

  testWidgets('回读失败锁定表单，重试只读取并显示服务器最新资料', (tester) async {
    var written = false;
    var failRead = true;
    await open(
      tester,
      respond: (request) async {
        if (request.method == 'PUT') {
          written = true;
          stored['name'] = '新名称';
          return meReply({
            'user': {'id': 42, 'username': 'alice'},
          });
        }
        if (written && failRead) {
          return meReply({
            'error': {'code': 'unavailable'},
          }, status: 503);
        }
        return meReply({'user': stored});
      },
    );
    await tester.enterText(find.byType(TextField).first, '新名称');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField).first).enabled,
      isFalse,
    );
    expect(find.text('保存'), findsNothing);
    failRead = false;
    await tester.ensureVisible(find.text('重试'));
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('新名称'), findsOneWidget);
    expect(adapter.requests.where((r) => r.method == 'PUT'), hasLength(1));
    expect(
      tester.widget<TextField>(find.byType(TextField).first).enabled,
      isTrue,
    );
  });

  testWidgets('离开未保存页面需确认，取消保留草稿，确认后返回', (tester) async {
    await open(tester, pushPage: true);
    await tester.enterText(find.byType(TextField).first, '草稿');
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('放弃未保存的修改？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('草稿'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('打开资料'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(adapter.requests.where((r) => r.method == 'PUT'), isEmpty);
  });

  for (final applied in [true, false]) {
    testWidgets('PUT 响应丢失后只读核对，已落库=$applied', (tester) async {
      await open(
        tester,
        respond: (request) async {
          if (request.method == 'PUT') {
            if (applied) stored['name'] = '我的草稿';
            throw DioException(
              requestOptions: request,
              type: DioExceptionType.receiveTimeout,
            );
          }
          return meReply({'user': stored});
        },
      );
      await tester.enterText(find.byType(TextField).first, '我的草稿');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('保存'));
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      final l10n = tester.element(find.byType(NodeLocMePage)).l10n;
      expect(find.text(l10n.user_nodeLocWriteUncertain), findsOneWidget);
      expect(find.text(l10n.user_nodeLocReadbackPending), findsNothing);
      expect(find.text('保存'), findsNothing);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).enabled,
        isFalse,
      );
      await tester.ensureVisible(find.text('重试'));
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('我的草稿'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).enabled,
        isTrue,
      );
      expect(
        find.text(l10n.forumPrefs_saved),
        applied ? findsOneWidget : findsNothing,
      );
      expect(
        find.text(l10n.user_nodeLocReadbackMismatch),
        applied ? findsNothing : findsOneWidget,
      );
      expect(adapter.requests.map((r) => r.method), [
        'GET',
        'GET',
        'PUT',
        'GET',
      ]);
      expect(tester.takeException(), isNull);
    });
  }
}
