import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/models/nodeloc_history.dart';
import 'package:fluxdo/pages/nodeloc_history_page.dart';
import 'package:fluxdo/pages/nodeloc_node_detail_page.dart';
import 'package:fluxdo/pages/nodeloc_topic_detail_page.dart';
import 'package:fluxdo/providers/theme_provider.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/nodeloc/nodeloc_auth_test.dart' show AuthAdapter, authReply;

const _item = {
  'id': 55,
  'kind': 'topic',
  'viewed_at': '2026-12-14T15:41:19.50519+08:00',
  'group': 'today',
  'state': 'ok',
  'topic_id': 42,
  'topic_title': '第一条记录',
  'node_slug': 'test-node',
  'node_name': '示例节点',
  'read_post_number': 27,
  'new_replies': 1,
  'finished': false,
};
const _node = {
  'id': 76,
  'kind': 'node',
  'viewed_at': '2026-12-14T09:01:46.321649+08:00',
  'group': 'today',
  'state': 'ok',
  'node_slug': 'test-node',
  'node_name': '示例节点',
  'topics_viewed': 2,
};
const _cursor = '1797234076860534_387974';
const _page = {
  'items': [_item],
  'paused': true,
  'retention_days': 90,
  'undo_seconds': 600,
  'shown': 19,
  'total': 19,
  'resume': {'topic_id': 42, 'read_post_number': 27},
};

Future<NodeLocSession> _open(WidgetTester tester, AuthAdapter adapter) async {
  final session = NodeLocSession(NodeLocSiteConfig.production)
    ..setAccount(userId: 1, bearerToken: 'test-account');
  addTearDown(session.dispose);
  addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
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
          home: NodeLocHistoryPage(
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
  return session;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.tap(target);
  await tester.pumpAndSettle();
}

ResponseBody _limited(int seconds) => ResponseBody.fromString(
  '{}',
  429,
  headers: {
    'retry-after': ['$seconds'],
  },
);

Future<Completer<ResponseBody>> _clearWithSlowRead(
  WidgetTester tester,
  AuthAdapter adapter,
) async {
  final pending = Completer<ResponseBody>();
  adapter.respond = (request) => request.method == 'POST'
      ? authReply({'removed': 1, 'undo': 'test'})
      : pending.future;
  await _tap(tester, find.byTooltip('清空历史'));
  await tester.tap(find.text('清除'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump(const Duration(seconds: 1));
  expect(adapter.requests.map((request) => request.method), [
    'GET',
    'POST',
    'GET',
  ]);
  expect(find.text('撤销'), findsOneWidget);
  expect(find.text('暂无浏览历史'), findsNothing);
  return pending;
}

void main() {
  test('保留时间偏移和不透明游标，拒绝无效条目与游标', () {
    final page = NodeLocHistoryPageData.fromJson({
      ..._page,
      'next_cursor': _cursor,
    });
    expect(
      page.items.single.viewedAt.toUtc(),
      DateTime.utc(2026, 12, 14, 7, 41, 19, 505, 190),
    );
    expect(page.nextCursor, _cursor);
    for (final cursor in [null, '', '  ']) {
      expect(
        NodeLocHistoryPageData.fromJson({..._page, 'next_cursor': cursor})
            .nextCursor,
        isNull,
      );
    }
    expect(
      () => NodeLocHistoryPageData.fromJson({..._page, 'next_cursor': 3}),
      throwsFormatException,
    );
    expect(
      () => NodeLocHistoryItem.fromJson({..._item, 'id': 0}),
      throwsFormatException,
    );
    expect(
      () => NodeLocHistoryItem.fromJson({..._item, 'viewed_at': 'invalid'}),
      throwsFormatException,
    );
  });

  test('受限节点、缺少目标的节点和未知类型不展示名称或跳转', () {
    for (final record in [
      {..._node, 'state': 'unavailable'},
      {..._node, 'node_slug': ' '},
      {..._node, 'node_name': ''},
      {..._node, 'kind': 'unknown'},
      {..._item, 'topic_id': 0},
    ]) {
      final item = NodeLocHistoryItem.fromJson(record);
      expect(item.title, isNull);
      expect(item.nodeSlug, isNull);
      expect(item.topicId, isNull);
    }
  });

  testWidgets('总数不变时沿游标加载混合历史，按节点 slug 跳转，返回刷新', (tester) async {
    const secondCursor = '1797227633661621_394024';
    final adapter = AuthAdapter(
      (_) => authReply({..._page, 'next_cursor': _cursor}),
    );
    await _open(tester, adapter);
    adapter.respond = (_) => authReply({
      ..._page,
      'items': [_node],
      'next_cursor': secondCursor,
      'resume': null,
    });
    await _tap(tester, find.text('加载更多历史记录'));
    adapter.respond = (_) => authReply({
      ..._page,
      'items': [
        {..._item, 'id': 30, 'topic_title': '末页主题', 'group': 'month'},
      ],
      'next_cursor': null,
      'resume': null,
    });
    await _tap(tester, find.text('加载更多历史记录'));
    expect(find.text('加载更多历史记录'), findsNothing);
    expect(find.textContaining('节点详情'), findsOneWidget);
    final node = find.text('示例节点');
    final nodeTop = tester.getTopLeft(node).dy;
    expect(tester.getTopLeft(find.text('第一条记录')).dy, lessThan(nodeTop));
    expect(tester.getTopLeft(find.text('末页主题')).dy, greaterThan(nodeTop));
    expect(
      adapter.requests.map((request) => request.uri.queryParameters['cursor']),
      [null, _cursor, secondCursor],
    );
    adapter.respond = (_) => authReply({}, 404);
    await _tap(tester, node);
    final detail = find.byType(NodeLocNodeDetailPage);
    expect(tester.widget<NodeLocNodeDetailPage>(detail).slug, 'test-node');
    expect(adapter.requests.last.uri.path, '/api/v1/nodes/test-node');
    adapter.respond = (_) => authReply({'items': []});
    Navigator.of(tester.element(detail)).pop();
    await tester.pumpAndSettle();
    expect(find.text('暂无浏览历史'), findsOneWidget);
    expect(adapter.requests.last.uri.path, '/api/v1/history');
    expect(adapter.requests.last.uri.queryParameters['cursor'], isNull);
  });

  testWidgets('首屏和翻页可重试，按记录去重且保序，重复游标停止，隐藏不可用目标', (tester) async {
    final adapter = AuthAdapter((_) => authReply({}, 500));
    final session = await _open(tester, adapter);
    adapter.respond = (_) => authReply({..._page, 'next_cursor': _cursor});
    await _tap(tester, find.text('重试'));
    expect(find.text('账号浏览历史保留 90 天'), findsOneWidget);
    expect(find.textContaining('已暂停记录'), findsOneWidget);
    adapter.respond = (_) => authReply({}, 500);
    await _tap(tester, find.text('加载更多历史记录'));
    expect(find.text('第一条记录'), findsOneWidget);
    adapter.respond = (_) => authReply({
      'items': [
        _item,
        {..._item, 'id': 67, 'topic_title': '同主题另一条记录'},
        {..._item, 'id': 3, 'state': 'unavailable', 'topic_title': '受限标题'},
      ],
      'next_cursor': _cursor,
    });
    await _tap(tester, find.text('加载失败，点击重试'));
    expect(find.text('加载更多历史记录'), findsNothing);
    expect(find.text('受限标题'), findsNothing);
    expect(
      tester.getTopLeft(find.text('第一条记录')).dy,
      lessThan(tester.getTopLeft(find.text('同主题另一条记录')).dy),
    );
    await _tap(tester, find.text('此内容不可用'));
    expect(
      adapter.requests.map((request) => request.uri.queryParameters['cursor']),
      [null, null, _cursor, _cursor],
    );
    for (final request in adapter.requests) {
      expect(request.method, 'GET');
      expect(request.uri.path, '/api/v1/history');
      expect(request.uri.queryParameters['limit'], '30');
    }
    session.setAnonymous();
    await tester.pump();
    expect(find.text('未登录或登录已过期'), findsOneWidget);
    expect(find.text('第一条记录'), findsNothing);
    expect(find.byTooltip('清空历史'), findsNothing);
    expect(adapter.requests, hasLength(4));
  });

  testWidgets('首屏限流阻止下拉刷新，等待结束仅恢复手动重试', (tester) async {
    final adapter = AuthAdapter((_) => _limited(60));
    await _open(tester, adapter);
    expect(find.text('请求过于频繁，请稍后再试'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 400));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 55));
    expect(find.text('重试'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    expect(adapter.requests, hasLength(1));
    adapter.respond = (_) => authReply(_page);
    await _tap(tester, find.text('重试'));
    expect(find.text('第一条记录'), findsOneWidget);
  });

  testWidgets('翻页限流保留列表和游标，删除与清空均需等待', (tester) async {
    final adapter = AuthAdapter(
      (_) => authReply({..._page, 'next_cursor': _cursor}),
    );
    await _open(tester, adapter);
    adapter.respond = (_) => _limited(10);
    await _tap(tester, find.text('加载更多历史记录'));
    expect(find.text('请求过于频繁，请稍后再试'), findsOneWidget);
    expect(find.text('加载失败，点击重试'), findsNothing);
    expect(find.text('第一条记录'), findsOneWidget);
    final buttons = tester.widgetList<IconButton>(find.byType(IconButton));
    expect(
      buttons.map((button) => button.tooltip),
      containsAll(['删除', '清空历史']),
    );
    expect(buttons.map((button) => button.onPressed), everyElement(isNull));
    await _tap(tester, find.byTooltip('删除'));
    expect(find.byType(NodeLocTopicDetailPage), findsNothing);
    await tester.pump(const Duration(seconds: 10));
    expect(adapter.requests, hasLength(2));
    adapter.respond = (_) => authReply({
      'items': [_node],
    });
    await _tap(tester, find.text('加载失败，点击重试'));
    expect(adapter.requests.last.uri.queryParameters['cursor'], _cursor);
    expect(find.text('示例节点'), findsOneWidget);
  });

  testWidgets('删除限流缺少等待头时等待 30 秒，切换账号隔离列表和冷却', (tester) async {
    final adapter = AuthAdapter((_) => authReply(_page));
    final session = await _open(tester, adapter);
    adapter.respond = (_) => authReply({}, 429);
    await _tap(tester, find.byTooltip('删除'));
    await _tap(tester, find.text('删除'));
    expect(find.text('请求过于频繁，请稍后再试'), findsOneWidget);
    expect(find.text('第一条记录'), findsOneWidget);
    adapter.respond = (_) => authReply({
      'items': [_node],
    });
    session.setAccount(userId: 2, bearerToken: 'second-account');
    await tester.pumpAndSettle();
    expect(find.text('示例节点'), findsOneWidget);
    expect(find.text('请求过于频繁，请稍后再试'), findsNothing);
    session.setAccount(userId: 1, bearerToken: 'first-account');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 27));
    expect(find.text('示例节点'), findsNothing);
    expect(find.text('请求过于频繁，请稍后再试'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(adapter.requests, hasLength(3));
    expect(find.text('重试'), findsOneWidget);
  });

  testWidgets('按主题 ID 跳转，历史中的楼层不覆盖详情恢复位置，返回刷新', (tester) async {
    final adapter = AuthAdapter((_) => authReply(_page));
    await _open(tester, adapter);
    adapter.respond = (_) => authReply({}, 404);
    await _tap(tester, find.text('第一条记录'));
    final detail = tester.widget<NodeLocTopicDetailPage>(
      find.byType(NodeLocTopicDetailPage),
    );
    expect(detail.topicId, 42);
    expect(detail.initialPostNumber, isNull);
    adapter.respond = (_) => authReply({'items': []});
    Navigator.of(tester.element(find.byType(NodeLocTopicDetailPage))).pop();
    await tester.pumpAndSettle();
    expect(find.text('暂无浏览历史'), findsOneWidget);
    expect(adapter.requests.last.uri.path, '/api/v1/history');
  });

  for (final status in [401, 403]) {
    testWidgets('翻页 $status 清除历史和隐私状态', (tester) async {
      final adapter = AuthAdapter(
        (_) => authReply({..._page, 'next_cursor': _cursor}),
      );
      await _open(tester, adapter);
      adapter.respond = (_) => authReply({}, status);
      await _tap(tester, find.text('加载更多历史记录'));
      expect(find.text('第一条记录'), findsNothing);
      expect(find.textContaining('已暂停记录'), findsNothing);
      expect(
        find.text(status == 401 ? '未登录或登录已过期' : '没有权限执行此操作'),
        findsOneWidget,
      );
    });
  }

  testWidgets('单条删除可取消，失败不移除，成功后回读和撤销只操作历史', (tester) async {
    final adapter = AuthAdapter((_) => authReply(_page));
    await _open(tester, adapter);
    await _tap(tester, find.byTooltip('删除'));
    await _tap(tester, find.text('取消'));
    expect(adapter.requests, hasLength(1));
    adapter.respond = (_) => authReply({}, 500);
    await _tap(tester, find.byTooltip('删除'));
    await _tap(tester, find.text('删除'));
    expect(find.text('第一条记录'), findsOneWidget);
    expect(find.text('请求未完成，请重试。'), findsOneWidget);
    final pending = Completer<ResponseBody>();
    adapter.respond = (request) =>
        request.method == 'DELETE' ? pending.future : authReply({'items': []});
    await _tap(tester, find.byTooltip('删除'));
    await _tap(tester, find.text('删除'));
    expect(
      tester.widget<IconButton>(find.byType(IconButton).last).onPressed,
      isNull,
    );
    const undo = '1234567890123456789';
    pending.complete(authReply({'removed': 1, 'undo': undo}));
    await tester.pumpAndSettle();
    expect(find.text('暂无浏览历史'), findsOneWidget);
    adapter.respond = (request) => request.method == 'POST'
        ? authReply({'restored': 1})
        : authReply(_page);
    await _tap(tester, find.text('撤销'));
    expect(find.text('第一条记录'), findsOneWidget);
    expect(find.text('撤销'), findsNothing);
    expect(
      adapter.requests.map(
        (request) => '${request.method} ${request.uri.path}',
      ),
      [
        'GET /api/v1/history',
        'DELETE /api/v1/history/55',
        'DELETE /api/v1/history/55',
        'GET /api/v1/history',
        'POST /api/v1/history/restore',
        'GET /api/v1/history',
      ],
    );
    expect(jsonDecode(adapter.requests[4].data as String), {'undo': undo});
  });

  testWidgets('恢复数量为零或无效时保留撤销入口，重试成功才回读', (tester) async {
    final adapter = AuthAdapter((_) => authReply(_page));
    await _open(tester, adapter);
    adapter.respond = (request) => request.method == 'DELETE'
        ? authReply({'removed': 1, 'undo': 'test'})
        : authReply({'items': []});
    await _tap(tester, find.byTooltip('删除'));
    await _tap(tester, find.text('删除'));
    for (final count in [0, -1, '1']) {
      adapter.respond = (_) => authReply({'restored': count});
      await _tap(tester, find.text('撤销'));
      expect(adapter.requests.last.uri.path, '/api/v1/history/restore');
      expect(find.text('请求未完成，请重试。'), findsOneWidget);
      expect(find.text('撤销'), findsOneWidget);
    }
    adapter.respond = (request) => request.method == 'POST'
        ? authReply({'restored': 1})
        : authReply(_page);
    await _tap(tester, find.text('撤销'));
    expect(find.text('第一条记录'), findsOneWidget);
    expect(find.text('请求未完成，请重试。'), findsNothing);
    expect(find.text('撤销'), findsNothing);
  });

  testWidgets('清空只提交历史，撤销入口按服务端时限过期', (tester) async {
    final adapter = AuthAdapter((_) => authReply(_page));
    await _open(tester, adapter);
    adapter.respond = (request) => request.method == 'POST'
        ? authReply({'removed': 2, 'undo': 'test'})
        : authReply({'items': []});
    await _tap(tester, find.byTooltip('清空历史'));
    await _tap(tester, find.text('清除'));
    expect(adapter.requests[1].uri.path, '/api/v1/history/clear');
    expect(find.text('撤销'), findsOneWidget);
    await tester.pump(const Duration(seconds: 601));
    expect(find.text('撤销'), findsNothing);
  });

  testWidgets('撤销可抢占慢回读，重复点击和迟到响应不影响恢复', (tester) async {
    final adapter = AuthAdapter(
      (_) => authReply({..._page, 'undo_seconds': 5}),
    );
    await _open(tester, adapter);
    final pending = await _clearWithSlowRead(tester, adapter);
    final restore = Completer<ResponseBody>();
    adapter.respond = (request) =>
        request.method == 'POST' ? restore.future : authReply(_page);
    await tester.tap(find.text('撤销'));
    await tester.pump();
    await tester.tap(find.text('撤销'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(adapter.requests, hasLength(4));
    expect(adapter.requests.last.uri.path, '/api/v1/history/restore');
    restore.complete(authReply({'restored': 1}));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6));
    pending.complete(authReply({'items': []}));
    await tester.pumpAndSettle();
    expect(find.text('第一条记录'), findsOneWidget);
    expect(find.text('撤销'), findsNothing);
    expect(adapter.requests, hasLength(5));
  });

  testWidgets('抢占回读后撤销被限流或失败，保留重试入口且不误报空列表', (tester) async {
    final adapter = AuthAdapter((_) => authReply(_page));
    await _open(tester, adapter);
    final pending = await _clearWithSlowRead(tester, adapter);
    adapter.respond = (_) => _limited(10);
    await _tap(tester, find.text('撤销'));
    pending.complete(authReply({'items': []}));
    await tester.pumpAndSettle();
    expect(find.text('请求过于频繁，请稍后再试'), findsOneWidget);
    expect(find.text('暂无浏览历史'), findsNothing);
    await _tap(tester, find.text('撤销'));
    await tester.pump(const Duration(seconds: 10));
    expect(adapter.requests, hasLength(4));
    adapter.respond = (_) => authReply({}, 500);
    await _tap(tester, find.text('撤销'));
    expect(find.text('请求未完成，请重试。'), findsOneWidget);
    expect(find.text('暂无浏览历史'), findsNothing);
    expect(find.text('重试'), findsOneWidget);
    adapter.respond = (request) => request.method == 'POST'
        ? authReply({'restored': 1})
        : authReply(_page);
    await _tap(tester, find.text('撤销'));
    expect(find.text('第一条记录'), findsOneWidget);
    expect(adapter.requests, hasLength(7));
  });

  testWidgets('回读限流不延长撤销时限，等待结束后手动刷新', (tester) async {
    final adapter = AuthAdapter(
      (_) => authReply({..._page, 'undo_seconds': 5}),
    );
    await _open(tester, adapter);
    adapter.respond = (request) => request.method == 'POST'
        ? authReply({'removed': 1, 'undo': 'test'})
        : _limited(10);
    await _tap(tester, find.byTooltip('清空历史'));
    await _tap(tester, find.text('清除'));
    expect(find.text('请求过于频繁，请稍后再试'), findsOneWidget);
    await _tap(tester, find.text('撤销'));
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('撤销'), findsNothing);
    expect(find.text('重试'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    expect(adapter.requests, hasLength(3));
    adapter.respond = (_) => authReply({'items': []});
    await _tap(tester, find.text('重试'));
    expect(find.text('暂无浏览历史'), findsOneWidget);
  });

  testWidgets('末页无游标时保留最后一条记录，删除被拒后清空账号内容', (tester) async {
    final adapter = AuthAdapter(
      (_) => authReply({..._page, 'next_cursor': _cursor}),
    );
    await _open(tester, adapter);
    adapter.respond = (_) => authReply({
      'items': [
        {..._item, 'id': 12, 'topic_title': '最后一条'},
      ],
    });
    await _tap(tester, find.text('加载更多历史记录'));
    expect(find.text('第一条记录'), findsOneWidget);
    expect(find.text('最后一条'), findsOneWidget);
    expect(find.text('加载更多历史记录'), findsNothing);
    adapter.respond = (_) => authReply({}, 403);
    await _tap(tester, find.byTooltip('删除').last);
    await _tap(tester, find.text('删除'));
    expect(adapter.requests.last.uri.path, '/api/v1/history/12');
    expect(find.text('第一条记录'), findsNothing);
    expect(find.text('最后一条'), findsNothing);
    expect(find.text('没有权限执行此操作'), findsOneWidget);
  });

  testWidgets('删除时切换身份，旧响应不产生撤销入口或跨账号回读', (tester) async {
    final adapter = AuthAdapter((_) => authReply(_page));
    final session = await _open(tester, adapter);
    final pending = Completer<ResponseBody>();
    adapter.respond = (_) => pending.future;
    await _tap(tester, find.byTooltip('删除'));
    await _tap(tester, find.text('删除'));
    expect(adapter.requests.last.method, 'DELETE');
    adapter.respond = (_) => authReply({'items': []});
    session.setAccount(userId: 2, bearerToken: 'second-account');
    await tester.pumpAndSettle();
    pending.complete(authReply({'removed': 1, 'undo': 'old-account'}));
    await tester.pumpAndSettle();
    expect(find.text('撤销'), findsNothing);
    expect(find.text('暂无浏览历史'), findsOneWidget);
    expect(adapter.requests, hasLength(3));
  });

  testWidgets('确认时换号不写新账号，迟到的旧分页也不回填', (tester) async {
    final adapter = AuthAdapter(
      (_) => authReply({..._page, 'next_cursor': _cursor}),
    );
    final session = await _open(tester, adapter);
    await _tap(tester, find.byTooltip('清空历史'));
    session.setAccount(userId: 2, bearerToken: 'second-account');
    await tester.pumpAndSettle();
    await _tap(tester, find.text('清除'));
    final pending = Completer<ResponseBody>();
    adapter.respond = (_) => pending.future;
    await tester.tap(find.text('加载更多历史记录'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    expect(adapter.requests.last.uri.queryParameters['cursor'], _cursor);
    adapter.respond = (_) => authReply({'items': []});
    session.setAccount(userId: 1, bearerToken: 'new-account');
    await tester.pumpAndSettle();
    pending.complete(authReply(_page));
    await tester.pumpAndSettle();
    expect(find.text('暂无浏览历史'), findsOneWidget);
    expect(find.text('第一条记录'), findsNothing);
    expect(adapter.requests.map((request) => request.method), [
      'GET',
      'GET',
      'GET',
      'GET',
    ]);
  });
}
