import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/models/nodeloc_node_notification.dart';
import 'package:fluxdo/pages/nodeloc_node_detail_page.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:material_ui/material_ui.dart';
import 'package:common_ui/common_ui.dart';

final class _Adapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  ResponseBody? nextWriteResponse;
  bool joined = false;
  bool blocked = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body, [
    Future<void>? cancelFuture,
  ]) async {
    requests.add(options);
    final path = options.uri.path;
    if (path.endsWith('/node-blocks')) {
      return _json({
        'nodes': [
          if (blocked) {'slug': 'debug'},
        ],
      });
    }
    if (path.endsWith('/membership')) {
      joined = options.method == 'PUT';
      return ResponseBody.fromString('', 204);
    }
    if (path.endsWith('/favorite')) {
      return _json({'favorite': options.method == 'PUT'});
    }
    if (path.endsWith('/block')) {
      blocked = options.method == 'PUT';
      return ResponseBody.fromString('', 204);
    }
    if (options.method == 'PUT') {
      final response = nextWriteResponse;
      nextWriteResponse = null;
      if (response != null) return response;
      final level = (jsonDecode(options.data as String) as Map)['level'];
      return _json({'level': level, 'muted': level == 'muted'});
    }
    return _json({
      'node': {'id': 15, 'slug': 'debug', 'name': 'Debug', 'joined': joined},
    });
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object json) =>
    ResponseBody.fromString(jsonEncode(json), 200);

Future<void> _open(
  WidgetTester tester,
  _Adapter adapter, {
  NodeLocSession? session,
}) async {
  LocaleSettings.setLocale(AppLocale.zh);
  await tester.pumpWidget(
    TranslationProvider(
      child: MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: AppLocaleUtils.supportedLocales,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: NodeLocNodeDetailPage(
          slug: 'debug',
          createTransport: (language) => NodeLocApiTransport(
            acceptLanguage: language,
            apiBaseUrl: session == null
                ? 'https://www.nodeloc.com/api/v1'
                : null,
            session: session,
            adapter: adapter,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('匿名用户隐藏节点通知入口', (tester) async {
    final adapter = _Adapter();
    await _open(tester, adapter);
    expect(
      find.byType(
        SwipeDismissiblePopupMenuButton<NodeLocNodeNotificationLevel>,
      ),
      findsNothing,
    );
    expect(adapter.requests, hasLength(1));
    for (final label in ['节点成员', '节点收藏', '节点屏蔽']) {
      expect(find.byTooltip(label), findsNothing);
    }
  });

  testWidgets('成员、收藏和屏蔽菜单独立操作，退出账号隐藏写入口', (tester) async {
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 7, bearerToken: 'test-account');
    addTearDown(session.dispose);
    final adapter = _Adapter();
    await _open(tester, adapter, session: session);
    expect(find.text('已收藏'), findsNothing);
    for (final (menu, action, state) in [
      ('节点成员', '加入节点', '已加入'),
      ('节点收藏', '收藏节点', '已收藏'),
      ('节点屏蔽', '屏蔽节点', '已屏蔽'),
      ('节点成员', '退出节点', '未加入'),
      ('节点收藏', '取消收藏', '未收藏'),
      ('节点屏蔽', '取消屏蔽', '未屏蔽'),
    ]) {
      await tester.tap(find.byTooltip(menu));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(PopupMenuItem<bool>, action));
      await tester.pumpAndSettle();
      expect(find.text(state), findsOneWidget);
    }
    final writes = adapter.requests.where((r) => r.method != 'GET').toList();
    expect(writes.map((r) => r.method), [
      'PUT',
      'PUT',
      'PUT',
      'DELETE',
      'DELETE',
      'DELETE',
    ]);
    expect(writes.map((r) => r.uri.path.split('/').last), [
      'membership',
      'favorite',
      'block',
      'membership',
      'favorite',
      'block',
    ]);
    session.setAnonymous();
    await tester.pumpAndSettle();
    for (final label in ['节点成员', '节点收藏', '节点屏蔽']) {
      expect(find.byTooltip(label), findsNothing);
    }
  });

  testWidgets('节点菜单发送四种等级并仅按有效响应更新状态', (tester) async {
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 7, bearerToken: 'test-account');
    addTearDown(session.dispose);
    final adapter = _Adapter();
    await _open(tester, adapter, session: session);
    final menuButton = find.byType(
      SwipeDismissiblePopupMenuButton<NodeLocNodeNotificationLevel>,
    );
    expect(menuButton, findsOneWidget);
    await tester.tap(menuButton);
    await tester.pumpAndSettle();
    expect(find.text('通知等级未知'), findsOneWidget);
    expect(
      tester
          .widgetList<CheckedPopupMenuItem<NodeLocNodeNotificationLevel>>(
            find.byType(CheckedPopupMenuItem<NodeLocNodeNotificationLevel>),
          )
          .every((item) => !item.checked),
      isTrue,
    );
    for (final (label, value) in [
      ('所有新帖', 'watching'),
      ('热门帖', 'tracking'),
      ('关闭通知', 'normal'),
      ('屏蔽节点', 'muted'),
    ]) {
      await tester.tap(
        find.widgetWithText(
          CheckedPopupMenuItem<NodeLocNodeNotificationLevel>,
          label,
        ),
      );
      await tester.pumpAndSettle();
      expect(adapter.requests.last.method, 'PUT');
      expect(
        adapter.requests.last.uri.path,
        '/api/v1/nodes/debug/notification',
      );
      expect(jsonDecode(adapter.requests.last.data as String), {
        'level': value,
      });
      expect(find.byTooltip('节点通知：$label'), findsOneWidget);
      expect(
        adapter.requests.last.headers['authorization'],
        'Bearer test-account',
      );
      if (value != 'muted') {
        await tester.tap(menuButton);
        await tester.pumpAndSettle();
      }
    }
    await tester.tap(menuButton);
    await tester.pumpAndSettle();
    final items = tester
        .widgetList<CheckedPopupMenuItem<NodeLocNodeNotificationLevel>>(
          find.byType(CheckedPopupMenuItem<NodeLocNodeNotificationLevel>),
        );
    expect(
      items.where((item) => item.checked).single.value,
      NodeLocNodeNotificationLevel.muted,
    );
    adapter.nextWriteResponse = ResponseBody.fromString(
      '{"error":{"code":"forbidden","message":"无权操作"}}',
      403,
    );
    await tester.tap(
      find.byType(CheckedPopupMenuItem<NodeLocNodeNotificationLevel>).first,
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('节点通知：屏蔽节点'), findsOneWidget);
    session.setAccount(userId: 8, bearerToken: 'second-account');
    await tester.pumpAndSettle();
    expect(menuButton, findsOneWidget);
    expect(adapter.requests.last.method, 'GET');
    expect(
      adapter.requests.last.headers['authorization'],
      'Bearer second-account',
    );
    await tester.tap(menuButton);
    await tester.pumpAndSettle();
    expect(find.text('通知等级未知'), findsOneWidget);
    expect(
      tester
          .widgetList<CheckedPopupMenuItem<NodeLocNodeNotificationLevel>>(
            find.byType(CheckedPopupMenuItem<NodeLocNodeNotificationLevel>),
          )
          .every((item) => !item.checked),
      isTrue,
    );
  });
}
