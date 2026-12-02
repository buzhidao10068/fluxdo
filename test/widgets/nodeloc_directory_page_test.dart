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
