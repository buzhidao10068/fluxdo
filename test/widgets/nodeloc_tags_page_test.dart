import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/l10n/s.dart';
import 'package:fluxdo/models/nodeloc_tag.dart';
import 'package:fluxdo/pages/nodeloc_tags_page.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:common_ui/common_ui.dart';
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

ResponseBody _tags(List<Map<String, Object?>> tags) =>
    ResponseBody.fromString(jsonEncode({'tags': tags}), 200);

Future<void> _open(
  WidgetTester tester,
  _Adapter adapter, {
  String? node,
  String? selectedTag,
}) async {
  LocaleSettings.setLocale(AppLocale.zh);
  await tester.pumpWidget(
    TranslationProvider(
      child: MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: AppLocaleUtils.supportedLocales,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: NodeLocTagsPage(
          node: node,
          nodeName: node == null ? null : 'VPS',
          selectedTag: selectedTag,
          createTransport: (language) => NodeLocApiTransport(
            acceptLanguage: language,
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
  testWidgets('全站标签显示计数和已选状态，搜索清除后恢复目录', (tester) async {
    final adapter = _Adapter();
    adapter.responses.addAll([
      _tags([
        {'name': 'C++ / 中文&?', 'topic_count': 7},
        {'name': '无计数'},
      ]),
      _tags([]),
      _tags([
        {'name': '恢复目录'},
      ]),
    ]);
    await _open(tester, adapter, selectedTag: 'C++ / 中文&?');
    expect(adapter.requests.single.uri.path, '/api/v1/tags');
    expect(find.text('7 个话题'), findsOneWidget);
    expect(find.text('0 个话题'), findsNothing);
    expect(
      tester
          .widget<ListTile>(find.byKey(const ValueKey('C++ / 中文&?')))
          .selected,
      isTrue,
    );
    await tester.enterText(find.byType(TextField), ' C++ / 中文&? ');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.uri.queryParameters, {'q': 'C++ / 中文&?'});
    expect(find.text('未找到相关标签'), findsOneWidget);
    await tester.tap(find.byTooltip('清除'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.uri.queryParameters, isEmpty);
    expect(find.text('恢复目录'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(adapter.closed, isTrue);
  });

  testWidgets('节点标签错误展示服务端消息，重试及搜索保持节点范围', (tester) async {
    final adapter = _Adapter();
    adapter.responses.addAll([
      ResponseBody.fromString(
        '{"error":{"code":"members_only","message":"请先加入节点"}}',
        403,
      ),
      _tags([
        {'name': '优惠'},
      ]),
      _tags([
        {'name': '优惠'},
      ]),
    ]);
    await _open(tester, adapter, node: 'vps');
    expect(find.text('VPS的标签'), findsOneWidget);
    expect(find.text('请先加入节点'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.uri.path, '/api/v1/nodes/vps/tags');
    await tester.enterText(find.byType(TextField), '优惠');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(adapter.requests.last.uri.path, '/api/v1/tags');
    expect(adapter.requests.last.uri.queryParameters, {
      'q': '优惠',
      'node': 'vps',
    });
    expect(find.text('优惠'), findsNWidgets(2));
  });

  testWidgets('点击标签返回原始名称及计数', (tester) async {
    final adapter = _Adapter();
    adapter.responses.add(
      _tags([
        {'name': 'C++ / 中文&?', 'topic_count': 2},
      ]),
    );
    NodeLocTag? selected;
    LocaleSettings.setLocale(AppLocale.zh);
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          locale: const Locale('zh'),
          supportedLocales: AppLocaleUtils.supportedLocales,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                child: const Text('打开'),
                onPressed: () async {
                  selected = await Navigator.of(context).push<NodeLocTag>(
                    InteractionPageRoute(
                      builder: (_) => NodeLocTagsPage(
                        createTransport: (language) => NodeLocApiTransport(
                          acceptLanguage: language,
                          apiBaseUrl: 'https://www.nodeloc.com/api/v1',
                          adapter: adapter,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('C++ / 中文&?'));
    await tester.pumpAndSettle();
    expect(selected?.name, 'C++ / 中文&?');
    expect(selected?.topicCount, 2);
    expect(adapter.closed, isTrue);
  });
}
