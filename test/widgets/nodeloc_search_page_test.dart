import 'dart:convert';
import 'dart:typed_data';

import 'package:common_ui/common_ui.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/models/nodeloc_search.dart';
import 'package:fluxdo/pages/nodeloc_search_page.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:material_ui/material_ui.dart';

final class _Adapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  final responses = <ResponseBody>[];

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
  void close({bool force = false}) {}
}

ResponseBody _json(Map<String, Object?> value) =>
    ResponseBody.fromString(jsonEncode(value), 200);

NodeLocSearchPage _page(_Adapter adapter, {String? node}) => NodeLocSearchPage(
  node: node,
  nodeName: node == null ? null : 'VPS',
  createTransport: (language) => NodeLocApiTransport(
    acceptLanguage: language,
    apiBaseUrl: 'https://www.nodeloc.com/api/v1',
    adapter: adapter,
  ),
);

Future<void> _open(WidgetTester tester, Widget home) async {
  LocaleSettings.setLocale(AppLocale.zh);
  await tester.pumpWidget(
    TranslationProvider(
      child: MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: AppLocaleUtils.supportedLocales,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _submit(WidgetTester tester, String query) async {
  await tester.enterText(find.byType(TextField), query);
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('综合预览进入完整主题分页，保持关键词和节点', (tester) async {
    final adapter = _Adapter();
    adapter.responses.addAll([
      _json({
        'topics': [
          {'id': 10, 'title': '预览主题'},
        ],
        'has_more': true,
        'next_page': 2,
      }),
      _json({
        'topics': [
          {'id': 11, 'title': '完整主题'},
        ],
        'has_more': true,
        'next_page': 2,
      }),
      _json({
        'topics': [
          {'id': 12, 'title': '第二页主题'},
        ],
        'has_more': false,
      }),
    ]);
    await _open(tester, _page(adapter, node: 'vps'));
    expect(adapter.requests, isEmpty);
    await _submit(tester, ' VPS ');
    expect(find.text('预览主题'), findsOneWidget);
    expect(find.byKey(const ValueKey('search-load-more')), findsNothing);
    expect(adapter.requests.single.uri.queryParameters, {
      'q': 'VPS',
      'type': 'all',
      'node': 'vps',
      'page': '1',
    });
    await tester.tap(find.byKey(const ValueKey('search-more-topics')));
    await tester.pumpAndSettle();
    expect(find.text('预览主题'), findsNothing);
    expect(find.text('完整主题'), findsOneWidget);
    expect(adapter.requests.last.uri.queryParameters['type'], 'topics');
    await tester.tap(find.byKey(const ValueKey('search-load-more')));
    await tester.pumpAndSettle();
    expect(find.text('完整主题'), findsOneWidget);
    expect(find.text('第二页主题'), findsOneWidget);
    expect(adapter.requests.last.uri.queryParameters['page'], '2');
    expect(find.byKey(const ValueKey('search-load-more')), findsNothing);
  });

  testWidgets('建议失败仍能提交，用户结果进入原生资料页，清空输入清空结果', (tester) async {
    final adapter = _Adapter();
    adapter.responses.addAll([
      ResponseBody.fromString('{"error":{"message":"建议不可用"}}', 503),
      _json({
        'users': [
          {'username': 'vps', 'name': '用户名称'},
        ],
      }),
      _json({
        'user': {'id': 7, 'username': 'vps', 'name': '用户资料名称'},
      }),
    ]);
    await _open(tester, _page(adapter));
    await tester.enterText(find.byType(TextField), 'VPS');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(adapter.requests.single.uri.path, '/api/v1/search/suggest');
    expect(find.text('搜索出错'), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('用户名称'), findsOneWidget);
    final tile = tester.widget<ListTile>(
      find.byKey(const ValueKey('search-hit-users:vps')),
    );
    expect(tile.onTap, isNotNull);
    await tester.tap(find.byKey(const ValueKey('search-hit-users:vps')));
    await tester.pumpAndSettle();
    expect(find.text('用户资料名称'), findsOneWidget);
    expect(adapter.requests.last.uri.path, '/api/v1/users/vps');
    Navigator.of(tester.element(find.text('用户资料名称'))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('清除'));
    await tester.pumpAndSettle();
    expect(find.text('用户名称'), findsNothing);
    expect(adapter.requests, hasLength(3));
  });

  testWidgets('查询建议提交其原文，移除节点后搜索不再携带节点', (tester) async {
    final adapter = _Adapter();
    adapter.responses.addAll([
      _json({
        'queries': ['vps.cat'],
      }),
      _json({
        'topics': [
          {'id': 10, 'title': '建议搜索结果'},
        ],
      }),
      _json({}),
    ]);
    await _open(tester, _page(adapter, node: 'vps'));
    await tester.enterText(find.byType(TextField), 'vps');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('vps.cat'));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.uri.queryParameters['q'], 'vps.cat');
    expect(find.text('建议搜索结果'), findsOneWidget);
    tester.widget<InputChip>(find.byType(InputChip)).onDeleted!();
    await tester.pumpAndSettle();
    expect(
      adapter.requests.last.uri.queryParameters.containsKey('node'),
      isFalse,
    );
    expect(find.text('没有找到相关结果'), findsOneWidget);
  });

  testWidgets('标签结果返回原始名称供主题筛选使用', (tester) async {
    final adapter = _Adapter();
    adapter.responses.add(
      _json({
        'tags': [
          {'name': 'C++ / 中文&?', 'label': '展示标签'},
        ],
      }),
    );
    NodeLocSearchSelection? selected;
    await _open(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            child: const Text('打开'),
            onPressed: () async {
              selected = await Navigator.of(context)
                  .push<NodeLocSearchSelection>(
                    InteractionPageRoute(builder: (_) => _page(adapter)),
                  );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await _submit(tester, '中文');
    await tester.tap(find.text('展示标签'));
    await tester.pumpAndSettle();
    expect(selected?.hit.tagName, 'C++ / 中文&?');
    expect(selected?.hit.type, NodeLocSearchType.tags);
    expect(selected?.node, isNull);
  });
}
