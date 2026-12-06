import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/models/nodeloc_notification.dart';
import 'package:fluxdo/pages/nodeloc_notifications_page.dart';
import 'package:fluxdo/pages/nodeloc_topic_detail_page.dart';
import 'package:fluxdo/pages/nodeloc_topics_page.dart';
import 'package:fluxdo/providers/theme_provider.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:common_ui/common_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final class _Adapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  final responses = <ResponseBody>[];
  bool closed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body, [
    Future<void>? cancelFuture,
  ]) async {
    if (options.uri.path.endsWith('/notifications/stream')) {
      final stream = StreamController<Uint8List>();
      unawaited(cancelFuture?.then((_) => stream.close()));
      return ResponseBody(
        stream.stream,
        200,
        headers: {
          'content-type': ['text/event-stream'],
        },
      );
    }
    requests.add(options);
    return responses.removeAt(0);
  }

  @override
  void close({bool force = false}) => closed = true;
}

ResponseBody _json(Object? json, [int status = 200]) =>
    ResponseBody.fromString(jsonEncode(json), status);

Map<String, Object?> _page(
  List<Map<String, Object?>> items, {
  int? next,
  int unread = 0,
}) => {'notifications': items, 'next_before': next, 'unread': unread};

Future<NodeLocSession> _open(
  WidgetTester tester,
  _Adapter adapter, {
  bool loggedIn = true,
  Brightness brightness = Brightness.light,
  NodeLocSession? sharedSession,
  AppLocale language = AppLocale.zh,
}) async {
  final session = sharedSession ?? NodeLocSession(NodeLocSiteConfig.production);
  if (sharedSession == null) {
    if (loggedIn) session.setAccount(userId: 1, bearerToken: 'test-token');
    addTearDown(session.dispose);
  }
  addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
  LocaleSettings.setLocale(language);
  await tester.pumpWidget(
    TranslationProvider(
      child: MaterialApp(
        theme: ThemeData(brightness: brightness),
        locale: Locale.fromSubtags(
          languageCode: language.languageCode,
          scriptCode: language.scriptCode,
          countryCode: language.countryCode,
        ),
        supportedLocales: AppLocaleUtils.supportedLocales,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: NodeLocNotificationsPage(
          createTransport: (language) => NodeLocApiTransport(
            session: session,
            acceptLanguage: language,
            adapter: adapter,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return session;
}

Future<void> _filter(
  WidgetTester tester,
  NodeLocNotificationFilter filter,
) async {
  await tester.tap(
    find.byType(SwipeDismissiblePopupMenuButton<NodeLocNotificationFilter>),
  );
  await tester.pumpAndSettle();
  await tester.tap(
    find.byWidgetPredicate(
      (widget) =>
          widget is PopupMenuItem<NodeLocNotificationFilter> &&
          widget.value == filter,
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('已读限流时禁用写入入口，到期重试原操作且关闭页面安全释放', (tester) async {
    final item = {'id': 240, 'kind': 'reply', 'read': false};
    ResponseBody limited() => ResponseBody.fromString(
      '{}',
      429,
      headers: {
        'retry-after': ['5'],
      },
    );
    final adapter = _Adapter()
      ..responses.addAll([
        _json(_page([item], unread: 1)),
        limited(),
        limited(),
      ]);
    await _open(tester, adapter);
    await tester.tap(find.byTooltip('通知已读操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('将此条及更早的通知标为已读'));
    await tester.pumpAndSettle();
    expect(find.text('标记已读过于频繁，请等待后重试'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '重试'))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (widget) => widget is IconButton && widget.tooltip == '全部标为已读',
            ),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.byTooltip('通知已读操作'));
    await tester.pump();
    expect(find.text('标为已读'), findsNothing);
    expect(adapter.requests.where((r) => r.method == 'POST'), hasLength(1));
    await tester.pump(const Duration(seconds: 5));
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '重试'))
          .onPressed,
      isNotNull,
    );
    expect(adapter.requests.where((r) => r.method == 'POST'), hasLength(1));
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(
      adapter.requests
          .where((r) => r.method == 'POST')
          .map((r) => jsonDecode(r.data as String)),
      [
        {'up_to_id': 240},
        {'up_to_id': 240},
      ],
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('退出重进通知页及切换语言仍展示限流并禁用写入，到期恢复入口', (tester) async {
    final item = {'id': 240, 'kind': 'reply', 'read': false};
    final adapter = _Adapter()
      ..responses.addAll([
        _json(_page([item], unread: 1)),
        ResponseBody.fromString(
          '{}',
          429,
          headers: {
            'retry-after': ['30'],
          },
        ),
        _json(_page([item], unread: 1)),
        _json(_page([item], unread: 1)),
      ]);
    final session = await _open(tester, adapter);
    await tester.tap(find.byTooltip('全部标为已读'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await _open(tester, adapter, sharedSession: session);
    expect(find.text('标记已读过于频繁，请等待后重试'), findsOneWidget);
    IconButton readButton() {
      final l10n = tester.element(find.byType(NodeLocNotificationsPage)).l10n;
      return tester.widget<IconButton>(
        find.byWidgetPredicate(
          (w) => w is IconButton && w.tooltip == l10n.notification_markAllRead,
        ),
      );
    }

    expect(readButton().onPressed, isNull);
    await _open(
      tester,
      adapter,
      sharedSession: session,
      language: AppLocale.en,
    );
    expect(readButton().onPressed, isNull);
    await tester.pump(const Duration(seconds: 30));
    expect(readButton().onPressed, isNotNull);
    expect(adapter.requests.where((r) => r.method == 'POST'), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('账号切换后旧通知菜单不能提交给新账号', (tester) async {
    final adapter = _Adapter()
      ..responses.addAll([
        _json(
          _page([
            {'id': 240, 'kind': 'reply', 'read': false},
          ], unread: 1),
        ),
        _json(_page([])),
      ]);
    final session = await _open(tester, adapter);
    await tester.tap(find.byTooltip('通知已读操作'));
    await tester.pumpAndSettle();
    session.setAccount(userId: 2, bearerToken: 'account-b');
    await tester.pumpAndSettle();
    await tester.tap(find.text('标为已读'));
    await tester.pumpAndSettle();
    expect(adapter.requests.where((r) => r.method == 'POST'), isEmpty);
    expect(find.byKey(const ValueKey(240)), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('通知菜单支持单条、截至与全部已读，失败可重试', (tester) async {
    final item = {'id': 240, 'kind': 'reply', 'read': false};
    final adapter = _Adapter()
      ..responses.addAll([
        _json(_page([item], unread: 1)),
        _json({}, 503),
        ResponseBody.fromString('', 204),
        _json(_page([item], unread: 1)),
        ResponseBody.fromString('', 204),
        _json(_page([item], unread: 1)),
        ResponseBody.fromString('', 204),
        _json(_page([], unread: 0)),
      ]);
    await _open(tester, adapter);
    await tester.tap(find.byTooltip('通知已读操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('标为已读'));
    await tester.pumpAndSettle();
    expect(find.text('标记已读失败，请重试'), findsOneWidget);
    expect(find.byKey(const ValueKey(240)), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('通知已读操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('将此条及更早的通知标为已读'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('全部标为已读'));
    await tester.pumpAndSettle();
    expect(find.text('账号未读：0'), findsOneWidget);
    expect(
      adapter.requests
          .where((r) => r.method == 'POST')
          .map((r) => jsonDecode(r.data as String)),
      [
        {'id': 240},
        {'id': 240},
        {'up_to_id': 240},
        {},
      ],
    );
  });

  testWidgets('窄屏节点首页通知入口传递共享会话并可返回首页', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 1, bearerToken: 'account-a');
    addTearDown(session.dispose);
    final adapter = _Adapter()
      ..responses.addAll([
        _json({'topics': []}),
        _json(_page([], unread: 3)),
      ]);
    LocaleSettings.setLocale(AppLocale.zh);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: TranslationProvider(
          child: MaterialApp(
            locale: const Locale('zh'),
            supportedLocales: AppLocaleUtils.supportedLocales,
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: NodeLocTopicsPage(
              node: 'test-node',
              nodeName: '测试节点',
              createTransport: (language) => NodeLocApiTransport(
                session: session,
                acceptLanguage: language,
                adapter: adapter,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('通知'));
    await tester.pumpAndSettle();
    expect(find.byType(NodeLocNotificationsPage), findsOneWidget);
    expect(find.text('账号未读：3'), findsOneWidget);
    expect(adapter.requests.last.uri.path, '/api/v1/notifications');
    expect(adapter.requests.last.headers['authorization'], 'Bearer account-a');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(NodeLocTopicsPage), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('匿名展示登录提示且不发请求，登录和退出同步替换内容', (tester) async {
    final adapter = _Adapter();
    final session = await _open(tester, adapter, loggedIn: false);
    expect(find.text('登录后查看通知'), findsOneWidget);
    expect(adapter.requests, isEmpty);
    adapter.responses.add(
      _json(
        _page([
          {'id': 1, 'kind': 'system', 'topic_title': '账号私有通知'},
        ], unread: 6),
      ),
    );
    session.setAccount(userId: 1, bearerToken: 'test-token');
    await tester.pumpAndSettle();
    expect(find.text('账号私有通知'), findsOneWidget);
    expect(find.text('账号未读：6'), findsOneWidget);
    session.setAnonymous();
    await tester.pumpAndSettle();
    expect(find.text('账号私有通知'), findsNothing);
    expect(find.text('账号未读：6'), findsNothing);
    expect(find.text('登录后查看通知'), findsOneWidget);
    expect(adapter.requests, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(adapter.closed, isTrue);
  });

  testWidgets('真实样本显示聚合通知，筛选回复和未读，刷新不沿用游标', (tester) async {
    final fixtures = jsonDecode(
      File('test/fixtures/nodeloc_notifications.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    // 展示测试不下载真实头像；图片的鉴权隔离由 NodeLocImages 测试覆盖。
    for (final page in fixtures.values) {
      for (final item in page['notifications'] as List) {
        item['actor_avatar'] = null;
      }
    }
    final adapter = _Adapter()
      ..responses.addAll([
        _json(fixtures['all']),
        _json(fixtures['reply']),
        _json(fixtures['unread']),
        _json(fixtures['unread']),
      ]);
    await _open(tester, adapter);
    expect(find.text('投票 · Kingjames 等 3 人'), findsOneWidget);
    expect(find.text('提及 · info'), findsOneWidget);
    expect(find.textContaining('太感谢 @buzhidao10068'), findsOneWidget);
    expect(find.text('账号未读：0'), findsOneWidget);
    expect(adapter.requests, hasLength(1));
    await _filter(tester, NodeLocNotificationFilter.reply);
    expect(adapter.requests.last.uri.queryParameters['filter'], 'reply');
    expect(
      adapter.requests.last.uri.queryParameters.containsKey('before'),
      isFalse,
    );
    expect(find.text('回复 · user80'), findsOneWidget);
    expect(find.text('投票 · Kingjames 等 3 人'), findsNothing);
    await _filter(tester, NodeLocNotificationFilter.unread);
    expect(find.text('没有未读通知'), findsOneWidget);
    expect(find.text('加载更多通知'), findsNothing);
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.uri.queryParameters, {
      'filter': 'unread',
      'limit': '30',
    });
  });

  testWidgets('未知 kind 通用展示，未读状态保留，短页可加载且重复通知不追加', (tester) async {
    final item = {
      'id': 9,
      'kind': 'future_kind',
      'read': false,
      'topic_title': '未知类型内容',
    };
    final adapter = _Adapter()
      ..responses.addAll([
        _json(_page([item], next: 9, unread: 8)),
        _json(
          _page([
            item,
            {'id': 8, 'kind': 'system'},
          ], unread: 8),
        ),
      ]);
    await _open(tester, adapter);
    expect(find.byKey(const ValueKey(9)), findsOneWidget);
    expect(find.text('未读'), findsOneWidget);
    expect(find.text('账号未读：8'), findsOneWidget);
    expect(
      tester.widget<ListTile>(find.byKey(const ValueKey(9))).onTap,
      isNull,
    );
    await tester.tap(find.text('加载更多通知'));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.uri.queryParameters['before'], '9');
    expect(find.byKey(const ValueKey(9)), findsOneWidget);
    expect(find.byKey(const ValueKey(8)), findsOneWidget);
    expect(find.text('没有更多了'), findsOneWidget);
    expect(find.text('加载更多通知'), findsNothing);
    expect(
      adapter.requests.every((request) => request.method == 'GET'),
      isTrue,
    );
  });

  testWidgets('首屏与分页失败有重试入口，分页重试保留游标', (tester) async {
    final adapter = _Adapter()
      ..responses.addAll([
        _json({
          'error': {'message': '暂不可用'},
        }, 503),
        _json(
          _page([
            {'id': 8, 'kind': 'reply'},
          ], next: 8),
        ),
        _json({}, 503),
        _json(
          _page([
            {'id': 7, 'kind': 'reply'},
          ]),
        ),
      ]);
    await _open(tester, adapter);
    expect(find.text('暂不可用'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('加载更多通知'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey(8)), findsOneWidget);
    await tester.tap(find.text('加载失败，点击重试'));
    await tester.pumpAndSettle();
    expect(adapter.requests[2].uri.queryParameters['before'], '8');
    expect(adapter.requests[3].uri.queryParameters['before'], '8');
    expect(find.byKey(const ValueKey(7)), findsOneWidget);
  });

  testWidgets('点击通知将主题和楼层传给原生详情路由，不标记已读', (tester) async {
    final adapter = _Adapter()
      ..responses.addAll([
        _json(
          _page([
            {'id': 1, 'kind': 'reply', 'topic_id': 120887, 'post_number': 26},
          ]),
        ),
        _json({}, 404),
      ]);
    await _open(tester, adapter);
    await tester.tap(find.byKey(const ValueKey(1)));
    await tester.pumpAndSettle();
    final page = tester.widget<NodeLocTopicDetailPage>(
      find.byType(NodeLocTopicDetailPage),
    );
    expect(page.topicId, 120887);
    expect(page.initialPostNumber, 26);
    expect(adapter.requests.last.uri.path, '/api/v1/topics/120887');
    expect(
      adapter.requests.every((request) => request.method == 'GET'),
      isTrue,
    );
  });

  testWidgets('窄屏大字体和深色主题能展示未知通知', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final adapter = _Adapter()
      ..responses.add(
        _json(
          _page([
            {
              'id': 1,
              'kind': 'future_kind',
              'actor': '很长的用户名用于窄屏检查',
              'actor_count': 3,
              'topic_title': '长标题用于检查通知在窄屏下是否换行',
              'read': false,
            },
          ], unread: 999),
        ),
      );
    await _open(tester, adapter, brightness: Brightness.dark);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey(1)), findsOneWidget);
  });
}
