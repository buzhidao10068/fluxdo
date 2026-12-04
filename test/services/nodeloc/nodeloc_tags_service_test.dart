import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_tag.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_tags_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_tags_service.dart';

final class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);

  final Future<ResponseBody> Function(RequestOptions) respond;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body, [
    Future<void>? cancelFuture,
  ]) {
    requests.add(options);
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _tags(String name) => ResponseBody.fromString(
  jsonEncode({
    'tags': [
      {'name': name, 'topic_count': 3},
    ],
  }),
  200,
);

NodeLocApiTransport _transport(_Adapter adapter) => NodeLocApiTransport(
  apiBaseUrl: 'https://www.nodeloc.com/api/v1',
  acceptLanguage: 'zh-CN',
  adapter: adapter,
);

void main() {
  test('标签保留原始名称，缺失或异常计数不补零，名称保序去重', () {
    final tags = NodeLocTag.listFromJson({
      'tags': [
        {'name': 'C++ / 中文&?', 'topic_count': 3},
        {'name': '计数缺失'},
        {'name': '负数', 'topic_count': -1},
        {'name': '字符串', 'topic_count': '7'},
        {'name': 'C++ / 中文&?', 'topic_count': 4},
      ],
    });
    expect(tags.map((tag) => tag.name), ['C++ / 中文&?', '计数缺失', '负数', '字符串']);
    expect(tags.first.topicCount, 4);
    expect(tags.skip(1).map((tag) => tag.topicCount), everyElement(isNull));
    expect(() => tags.clear(), throwsUnsupportedError);
    expect(NodeLocTag.listFromJson({'tags': []}), isEmpty);
  });

  test('非法列表信封或标签名称报告解析错误', () {
    for (final value in <Object?>[
      null,
      {},
      {'tags': null},
      {
        'tags': [1],
      },
      {
        'tags': [{}],
      },
      {
        'tags': [
          {'name': ''},
        ],
      },
      {
        'tags': [
          {'name': 1},
        ],
      },
    ]) {
      expect(() => NodeLocTag.listFromJson(value), throwsFormatException);
    }
  });

  test('目录、搜索及节点标签使用站内端点，查询值只编码一次', () async {
    final adapter = _Adapter((_) async => _tags('C++ / 中文&?'));
    final transport = _transport(adapter);
    addTearDown(transport.close);
    final service = NodeLocTagsService(transport);
    await service.list();
    await service.list(query: '  C++ / 中文&?  ', node: 'vps');
    await service.list(query: '   ');
    await service.forNode('vps');
    expect(
      adapter.requests.map((request) => request.method),
      everyElement('GET'),
    );
    expect(adapter.requests.map((request) => request.uri.path), [
      '/api/v1/tags',
      '/api/v1/tags',
      '/api/v1/tags',
      '/api/v1/nodes/vps/tags',
    ]);
    expect(adapter.requests.map((request) => request.uri.queryParameters), [
      <String, String>{},
      {'q': 'C++ / 中文&?', 'node': 'vps'},
      <String, String>{},
      <String, String>{},
    ]);
    await expectLater(service.forNode(''), throwsArgumentError);
    expect(adapter.requests, hasLength(4));
  });

  test('搜索防抖且节点条件保留，清搜索恢复节点标签端点', () async {
    final adapter = _Adapter(
      (options) async => _tags(options.uri.queryParameters['q'] ?? '节点标签'),
    );
    final transport = _transport(adapter);
    addTearDown(transport.close);
    final controller = NodeLocTagsController(
      NodeLocTagsService(transport),
      node: 'vps',
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    final identity = controller.identity;
    controller.setQuery(' C ');
    expect(controller.tags, isEmpty);
    expect(controller.identity, isNot(same(identity)));
    expect(controller.isLoading, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    controller.setQuery(' C++ / 中文&? ');
    await Future<void>.delayed(const Duration(milliseconds: 299));
    expect(adapter.requests, hasLength(1));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(adapter.requests.last.uri.queryParameters, {
      'q': 'C++ / 中文&?',
      'node': 'vps',
    });
    expect(controller.tags.single.name, 'C++ / 中文&?');
    controller.setQuery('C++ / 中文&?');
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(adapter.requests, hasLength(2));
    controller.setQuery('');
    await Future<void>.delayed(const Duration(milliseconds: 310));
    expect(adapter.requests.last.uri.path, '/api/v1/nodes/vps/tags');
    expect(controller.tags.single.name, '节点标签');
  });

  test('新搜索结果不受旧请求迟到影响，刷新保留搜索并取消防抖', () async {
    final oldResponse = Completer<ResponseBody>();
    final adapter = _Adapter(
      (options) async => options.uri.queryParameters['q'] == '旧'
          ? oldResponse.future
          : _tags('新'),
    );
    final transport = _transport(adapter);
    addTearDown(transport.close);
    final controller = NodeLocTagsController(NodeLocTagsService(transport));
    addTearDown(controller.dispose);
    controller.setQuery('旧');
    await Future<void>.delayed(const Duration(milliseconds: 310));
    expect(adapter.requests, hasLength(1));
    controller.setQuery('新');
    await controller.refresh();
    await Future<void>.delayed(const Duration(milliseconds: 350));
    oldResponse.complete(_tags('旧'));
    expect(adapter.requests, hasLength(2));
    expect(adapter.requests.last.uri.queryParameters, {'q': '新'});
    expect(controller.tags.single.name, '新');
    expect(controller.error, isNull);
    expect(controller.isLoading, isFalse);
  });

  test('服务端错误支持重试，成功刷新清除错误', () async {
    var calls = 0;
    final adapter = _Adapter(
      (_) async => ++calls == 1
          ? ResponseBody.fromString(
              '{"error":{"code":"members_only","message":"仅成员可见"}}',
              403,
            )
          : _tags('可见标签'),
    );
    final transport = _transport(adapter);
    addTearDown(transport.close);
    final controller = NodeLocTagsController(NodeLocTagsService(transport));
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(controller.error, isA<NodeLocApiException>());
    expect(controller.tags, isEmpty);
    expect(controller.isLoading, isFalse);
    await controller.refresh();
    expect(controller.error, isNull);
    expect(controller.tags.single.name, '可见标签');
  });

  test('切换会话立即清除标签，旧账号请求不能污染新结果', () async {
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    session.setAccount(userId: 1, bearerToken: 'test-token');
    final oldResponse = Completer<ResponseBody>();
    final adapter = _Adapter(
      (options) async => options.headers.containsKey('authorization')
          ? oldResponse.future
          : _tags('匿名标签'),
    );
    final transport = NodeLocApiTransport(
      acceptLanguage: 'zh-CN',
      session: session,
      adapter: adapter,
    );
    addTearDown(transport.close);
    final controller = NodeLocTagsController(NodeLocTagsService(transport));
    addTearDown(controller.dispose);
    final oldLoad = controller.refresh();
    await Future<void>.delayed(Duration.zero);
    session.setAnonymous();
    expect(controller.tags, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    oldResponse.complete(_tags('账号标签'));
    await oldLoad;
    expect(controller.tags.single.name, '匿名标签');
    expect(adapter.requests.last.headers, isNot(contains('authorization')));
  });

  test('释放控制器取消防抖和在途请求', () async {
    final response = Completer<ResponseBody>();
    final adapter = _Adapter((_) => response.future);
    final transport = _transport(adapter);
    addTearDown(transport.close);
    final pendingSearch = NodeLocTagsController(NodeLocTagsService(transport));
    pendingSearch.setQuery('搜索');
    pendingSearch.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(adapter.requests, isEmpty);
    final controller = NodeLocTagsController(NodeLocTagsService(transport));
    final load = controller.refresh();
    await Future<void>.delayed(Duration.zero);
    controller.dispose();
    response.complete(_tags('迟到'));
    await load;
    expect(controller.tags, isEmpty);
  });
}
