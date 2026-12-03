import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/pages/nodeloc_directory_page.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:material_ui/material_ui.dart';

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
    requests.add(options);
    return responses.removeAt(0);
  }

  @override
  void close({bool force = false}) => closed = true;
}

ResponseBody _nodes(List<Map<String, Object?>> nodes, {String? cursor}) =>
    ResponseBody.fromString(
      jsonEncode({'nodes': nodes, 'next_cursor': ?cursor}),
      200,
    );

ResponseBody _nodeDetail({
  Map<String, Object?>? permissions,
  List<Map<String, Object?>>? rules,
  Map<String, Object?>? posting,
}) => ResponseBody.fromString(
  jsonEncode({
    'node': {'id': 15, 'slug': 'vps', 'name': 'VPS', 'description': 'VPS 节点介绍'},
    'rules': ?rules,
    'permissions': ?permissions,
    'posting': {
      'min_tags': 1,
      'tag_options': ['特价', '情报'],
      ...?posting,
    },
  }),
  200,
);

Future<void> _open(WidgetTester tester, _Adapter adapter) async {
  LocaleSettings.setLocale(AppLocale.zh);
  await tester.pumpWidget(
    TranslationProvider(
      child: MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: AppLocaleUtils.supportedLocales,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: NodeLocDirectoryPage(
          createTransport: (acceptLanguage) => NodeLocApiTransport(
            acceptLanguage: acceptLanguage,
            apiBaseUrl: 'https://www.nodeloc.com/api/v1',
            adapter: adapter,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('目录按 slug 打开详情并展示规则及明确无权限', (tester) async {
    final adapter = _Adapter();
    adapter.responses.addAll([
      _nodes([
        {'id': 15, 'slug': 'vps', 'name': 'VPS'},
      ]),
      _nodeDetail(
        permissions: {'create_topic': false, 'reply': false, 'moderate': false},
        rules: [
          {'title': '严禁无意义水帖！', 'description': '先搜索已有内容'},
        ],
      ),
    ]);
    await _open(tester, adapter);

    await tester.tap(find.text('VPS').first);
    await tester.pumpAndSettle();

    expect(adapter.requests.map((request) => request.uri.path), [
      '/api/v1/nodes',
      '/api/v1/nodes/vps',
    ]);
    expect(find.text('VPS 节点介绍'), findsOneWidget);
    expect(find.text('严禁无意义水帖！'), findsOneWidget);
    expect(find.text('先搜索已有内容'), findsOneWidget);
    expect(find.text('至少选择 1 个标签'), findsOneWidget);
    expect(find.text('特价、情报'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('管理节点'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('创建主题'), findsOneWidget);
    expect(find.text('回复'), findsOneWidget);
    expect(find.text('管理节点'), findsOneWidget);
    expect(find.text('无权限'), findsNWidgets(3));

    await tester.pumpWidget(const SizedBox.shrink());
    expect(adapter.closed, isTrue);
  });

  testWidgets('详情缺少规则和权限时显示未提供状态', (tester) async {
    final adapter = _Adapter();
    adapter.responses.addAll([
      _nodes([
        {'id': 15, 'slug': 'vps', 'name': 'VPS'},
      ]),
      _nodeDetail(),
    ]);
    await _open(tester, adapter);
    await tester.tap(find.text('VPS').first);
    await tester.pumpAndSettle();

    expect(find.text('暂无规则信息'), findsOneWidget);
    expect(find.text('此节点未设置规则'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('管理节点'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('未提供权限信息'), findsNWidgets(3));
  });

  testWidgets('详情明确返回空规则时显示未设置规则', (tester) async {
    final adapter = _Adapter();
    adapter.responses.addAll([
      _nodes([
        {'id': 15, 'slug': 'vps', 'name': 'VPS'},
      ]),
      _nodeDetail(rules: []),
    ]);
    await _open(tester, adapter);
    await tester.tap(find.text('VPS').first);
    await tester.pumpAndSettle();

    expect(find.text('此节点未设置规则'), findsOneWidget);
    expect(find.text('暂无规则信息'), findsNothing);
  });

  for (final (posting, expected) in <(Map<String, Object?>, String)>[
    ({'tags_restricted': true}, '标签选择受限'),
    ({'tags_restricted': false}, '标签选择不受限'),
    ({'tags_restricted': null}, '未提供标签限制信息'),
    ({}, '未提供标签限制信息'),
  ]) {
    testWidgets('详情标签限制 $posting 显示 $expected', (tester) async {
      final adapter = _Adapter();
      adapter.responses.addAll([
        _nodes([
          {'id': 15, 'slug': 'vps', 'name': 'VPS'},
        ]),
        _nodeDetail(posting: posting),
      ]);
      await _open(tester, adapter);
      await tester.tap(find.text('VPS').first);
      await tester.pumpAndSettle();

      expect(find.text(expected), findsOneWidget);
      for (final label in ['标签选择受限', '标签选择不受限', '未提供标签限制信息']) {
        if (label != expected) expect(find.text(label), findsNothing);
      }
    });
  }

  testWidgets('受限节点显示 403；不存在节点显示 404 并可重试', (tester) async {
    final adapter = _Adapter();
    adapter.responses.addAll([
      _nodes([
        {'id': 15, 'slug': 'vps', 'name': 'VPS'},
      ]),
      ResponseBody.fromString('{"error":{"code":"forbidden"}}', 403),
      ResponseBody.fromString('{"error":{"code":"not_found"}}', 404),
    ]);
    await _open(tester, adapter);
    await tester.tap(find.text('VPS').first);
    await tester.pumpAndSettle();
    expect(find.text('无权查看此节点'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('未找到此节点'), findsOneWidget);
    expect(adapter.requests.map((request) => request.uri.path), [
      '/api/v1/nodes',
      '/api/v1/nodes/vps',
      '/api/v1/nodes/vps',
    ]);
  });

  testWidgets('首屏重试后可翻页；翻页失败时保留结果和 cursor', (tester) async {
    final adapter = _Adapter();
    adapter.responses.addAll([
      ResponseBody.fromString('unavailable', 503),
      _nodes([
        {'id': 1, 'slug': 'cloud', 'name': '云服务'},
      ], cursor: 'next'),
      ResponseBody.fromString('unavailable', 503),
      _nodes([
        {'id': 2, 'parent_id': 1, 'slug': 'vps', 'name': 'VPS'},
      ]),
    ]);
    await _open(tester, adapter);
    expect(find.text('NodeLoc'), findsOneWidget);
    expect(find.text('加载失败'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('云服务'), findsOneWidget);
    await tester.tap(find.text('加载更多节点'));
    await tester.pumpAndSettle();
    expect(find.text('云服务'), findsOneWidget);
    await tester.tap(find.text('加载失败，点击重试'));
    await tester.pumpAndSettle();
    expect(find.text('VPS'), findsOneWidget);
    expect(adapter.requests.map((options) => options.uri.queryParameters), [
      {'cursor': ''},
      {'cursor': ''},
      {'cursor': 'next'},
      {'cursor': 'next'},
    ]);
    expect(adapter.requests.map((options) => options.uri.path).toSet(), {
      '/api/v1/nodes',
    });
    expect(adapter.requests.first.headers['accept-language'], 'zh');

    await tester.pumpWidget(const SizedBox.shrink());
    expect(adapter.closed, isTrue);
  });

  testWidgets('输入关键词清空旧内容；空结果仍可刷新和清除搜索', (tester) async {
    final adapter = _Adapter();
    adapter.responses.addAll([
      _nodes([
        {'id': 1, 'slug': 'cloud', 'name': '云服务'},
      ], cursor: 'next'),
      _nodes([]),
      _nodes([]),
      _nodes([
        {'id': 1, 'slug': 'cloud', 'name': '云服务'},
      ]),
    ]);
    await _open(tester, adapter);
    await tester.enterText(find.byType(TextField), 'vps');
    await tester.pump();
    expect(find.text('云服务'), findsNothing);
    expect(find.text('加载更多节点'), findsNothing);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('未找到节点'), findsOneWidget);

    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(find.text('未找到节点'), findsOneWidget);
    await tester.tap(find.byTooltip('清除'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('云服务'), findsOneWidget);
    expect(adapter.requests.map((options) => options.uri.queryParameters), [
      {'cursor': ''},
      {'q': 'vps', 'cursor': ''},
      {'q': 'vps', 'cursor': ''},
      {'cursor': ''},
    ]);
  });
}
