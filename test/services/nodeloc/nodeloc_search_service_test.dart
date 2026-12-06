import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_search.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_search_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_search_service.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';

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

ResponseBody _response(Object value, {int status = 200}) =>
    ResponseBody.fromString(jsonEncode(value), status);

Map<String, Object?> _sample() => {
  'q': 'VPS',
  'type': 'all',
  'page': 1,
  'has_more': false,
  'posts': [
    {
      'id': 1092635,
      'topic_id': 120747,
      'post_number': 1,
      'topic_title': '一键直连 VPS',
      'title_html': '一键直连 <mark>VPS</mark>',
      'excerpt': '云 VPS 收进浏览器',
      'blurb': '云 <mark>VPS</mark>',
      'author': 'leaflow',
      'node_slug': 'lottery',
    },
  ],
  'topics': [
    {
      'id': 120747,
      'title': '一键直连 VPS',
      'excerpt': '云 VPS 收进浏览器',
      'node_slug': 'lottery',
    },
  ],
  'nodes': [
    {'slug': 'vps', 'name': 'VPS', 'member_count': 2229},
  ],
  'users': [
    {'username': 'vps', 'name': '', 'avatar': null},
  ],
  'tags': [
    {'name': 'vps', 'label': 'VPS', 'topic_count': 1677},
  ],
};

Map<String, Object?> _topics(String title, {int id = 1, int? next}) => {
  'topics': [
    {'id': id, 'title': title},
  ],
  'has_more': next != null,
  'next_page': ?next,
};

NodeLocApiTransport _transport(_Adapter adapter, {NodeLocSession? session}) {
  final transport = NodeLocApiTransport(
    apiBaseUrl: session == null ? 'https://www.nodeloc.com/api/v1' : null,
    session: session,
    acceptLanguage: 'zh-CN',
    adapter: adapter,
  );
  addTearDown(transport.close);
  return transport;
}

NodeLocSearchController _controller(
  _Adapter adapter, {
  NodeLocSession? session,
  String? node,
}) {
  final controller = NodeLocSearchController(
    NodeLocSearchService(_transport(adapter, session: session)),
    node: node,
  );
  addTearDown(controller.dispose);
  return controller;
}

Future<void> _tick([int milliseconds = 10]) =>
    Future<void>.delayed(Duration(milliseconds: milliseconds));

void main() {
  test('真实搜索样本按纯文本和导航标识解析，节点无需数字 ID', () {
    final result = NodeLocSearchResultPage.fromJson(
      _sample(),
      type: NodeLocSearchType.all,
      page: 1,
    );
    final post = result.groups[NodeLocSearchType.posts]!.single;
    expect(post.title, '一键直连 VPS');
    expect(post.subtitle, '云 VPS 收进浏览器');
    expect(post.topicId, 120747);
    expect(post.postNumber, 1);
    expect(result.groups[NodeLocSearchType.nodes]!.single.nodeSlug, 'vps');
    expect(result.groups[NodeLocSearchType.users]!.single.title, 'vps');
    expect(result.groups[NodeLocSearchType.tags]!.single.tagName, 'vps');
    expect(result.nextPage, isNull);
    expect(() => result.groups.clear(), throwsUnsupportedError);
    expect(
      () => result.groups[NodeLocSearchType.posts]!.clear(),
      throwsUnsupportedError,
    );
  });

  test('建议支持嵌套节点、空名称与缺失可选字段，去重查询', () {
    final suggestions = NodeLocSearchSuggestions.fromJson({
      'queries': ['vps.cat', 'vps8', 'vps.cat', null, ' '],
      'topics': [
        {
          'id': 70930,
          'title': 'Linux VPS脚本',
          'node': {'slug': 'vps', 'name': 'VPS'},
        },
      ],
      'users': [
        {'username': 'vpsvps557', 'name': ''},
      ],
      'nodes': [
        {'slug': 'vps'},
      ],
      'tags': [
        {'name': 'VPS交易'},
      ],
    });
    expect(suggestions.queries, ['vps.cat', 'vps8']);
    expect(
      suggestions.groups[NodeLocSearchType.topics]!.single.nodeSlug,
      'vps',
    );
    expect(
      suggestions.groups[NodeLocSearchType.users]!.single.title,
      'vpsvps557',
    );
    expect(suggestions.groups[NodeLocSearchType.nodes]!.single.title, 'vps');
    expect(suggestions.groups[NodeLocSearchType.tags]!.single.title, 'VPS交易');
    expect(suggestions.groups, isNot(contains(NodeLocSearchType.posts)));
  });

  test('非法导航标识和响应形状报告格式错误', () {
    for (final type in NodeLocSearchType.values.where(
      (type) => type != NodeLocSearchType.all,
    )) {
      expect(
        () => NodeLocSearchResultPage.fromJson(
          {
            type.name: [{}],
          },
          type: type,
          page: 1,
        ),
        throwsFormatException,
      );
    }
    for (final data in <Object?>[
      null,
      [],
      {'topics': 'bad'},
      {
        'topics': [1],
      },
    ]) {
      expect(
        () => NodeLocSearchResultPage.fromJson(
          data,
          type: NodeLocSearchType.topics,
          page: 1,
        ),
        throwsFormatException,
      );
    }
    expect(
      () => NodeLocSearchHit.fromJson(NodeLocSearchType.posts, {
        'id': 1,
        'topic_id': 2,
        'post_number': 0,
      }),
      throwsFormatException,
    );
  });

  test('只消费当前类型，有效 next_page 原样推进，all 永不分页', () {
    for (final next in <Object?>[null, 0, 1, -1, 11, '2', 2.5]) {
      expect(
        NodeLocSearchResultPage.fromJson(
          {'topics': [], 'has_more': true, 'next_page': next},
          type: NodeLocSearchType.topics,
          page: 1,
        ).nextPage,
        isNull,
      );
    }
    final data = {
      'topics': [],
      'posts': '不应解析',
      'has_more': true,
      'next_page': 7,
    };
    final page = NodeLocSearchResultPage.fromJson(
      data,
      type: NodeLocSearchType.topics,
      page: 1,
    );
    expect(page.nextPage, 7);
    expect(page.groups.keys, [NodeLocSearchType.topics]);
    expect(
      NodeLocSearchResultPage.fromJson(
        {..._sample(), 'has_more': true, 'next_page': 2},
        type: NodeLocSearchType.all,
        page: 1,
      ).nextPage,
      isNull,
    );
    expect(
      NodeLocSearchResultPage.fromJson(
        {...data, 'next_page': 6},
        type: NodeLocSearchType.topics,
        page: 7,
      ).nextPage,
      isNull,
    );
  });

  test('全部类型使用 NodeLoc 端点与 page，关键词节点只编码一次', () async {
    final adapter = _Adapter((_) async => _response(_sample()));
    final service = NodeLocSearchService(_transport(adapter));
    for (final type in NodeLocSearchType.values) {
      await service.search(
        query: '  C++ / 中文&?  ',
        type: type,
        node: 'vps',
        page: 3,
      );
    }
    await service.suggest(query: 'VPS', node: 'vps');
    for (final request in adapter.requests.take(
      NodeLocSearchType.values.length,
    )) {
      expect(request.method, 'GET');
      expect(request.uri.path, '/api/v1/search');
      expect(request.uri.host, 'www.nodeloc.com');
      expect(request.uri.queryParameters, {
        'q': 'C++ / 中文&?',
        'type': request.queryParameters['type'],
        'page': '3',
        'node': 'vps',
      });
    }
    expect(adapter.requests.last.uri.path, '/api/v1/search/suggest');
    await expectLater(service.search(query: ''), throwsArgumentError);
    await expectLater(
      service.search(query: 'x', page: 11),
      throwsArgumentError,
    );
    expect(adapter.requests, hasLength(7));
  });

  test('分页去重更新原位置，空页按服务端页码继续，失败原页重试', () async {
    var failed = false;
    final adapter = _Adapter((options) async {
      switch (options.queryParameters['page']) {
        case 1:
          return _response(_topics('旧标题', next: 3));
        case 3:
          if (!failed) {
            failed = true;
            return _response({
              'error': {'message': '不可见'},
            }, status: 403);
          }
          return _response({
            'topics': [
              {'id': 1, 'title': '新标题'},
              {'id': 2, 'title': '第二条'},
            ],
            'has_more': true,
            'next_page': 5,
          });
        case 5:
          return _response({'topics': [], 'has_more': true, 'next_page': 9});
        default:
          return _response(_topics('末条', id: 3));
      }
    });
    final controller = _controller(adapter, node: 'vps');
    controller.setQuery('VPS');
    await controller.setType(NodeLocSearchType.topics);
    await controller.submit();
    await controller.loadMore();
    expect(controller.loadMoreError, isA<NodeLocApiException>());
    expect(controller.groups[NodeLocSearchType.topics]!.single.title, '旧标题');
    expect(controller.hasMore, isTrue);
    await controller.loadMore();
    expect(
      controller.groups[NodeLocSearchType.topics]!.map((hit) => hit.title),
      ['新标题', '第二条'],
    );
    await controller.loadMore();
    expect(controller.hasMore, isTrue);
    await controller.loadMore();
    expect(controller.hasMore, isFalse);
    expect(adapter.requests.map((request) => request.queryParameters['page']), [
      1,
      3,
      3,
      5,
      9,
    ]);
    expect(
      adapter.requests.map((request) => request.queryParameters['node']),
      everyElement('vps'),
    );
  });

  test('关键词、节点、类型改变立即清空且拒绝旧搜索', () async {
    for (final change in ['query', 'node', 'type']) {
      final old = Completer<ResponseBody>();
      var calls = 0;
      final adapter = _Adapter(
        (_) => ++calls == 1 ? old.future : Future.value(_response(_sample())),
      );
      final controller = _controller(adapter, node: 'old');
      controller.setQuery('old');
      final loading = controller.submit();
      await _tick();
      final identity = controller.identity;
      switch (change) {
        case 'query':
          controller.setQuery('new');
          break;
        case 'node':
          await controller.setNode('new');
          break;
        case 'type':
          await controller.setType(NodeLocSearchType.nodes);
          break;
      }
      expect(controller.identity, isNot(same(identity)));
      if (change == 'query') {
        expect(controller.groups, isEmpty);
        await controller.submit();
      }
      old.complete(_response(_topics('迟到旧数据')));
      await loading;
      expect(
        controller.groups[NodeLocSearchType.nodes]!.single.nodeSlug,
        'vps',
      );
      expect(controller.error, isNull);
    }
  });

  test('建议防抖失败后仍可搜索，提交取消迟到建议', () async {
    var suggestions = 0;
    final late = Completer<ResponseBody>();
    final adapter = _Adapter((options) async {
      if (options.uri.path.endsWith('/suggest')) {
        if (++suggestions == 1) return _response({}, status: 404);
        return late.future;
      }
      return _response(_sample());
    });
    final controller = _controller(adapter);
    controller.setQuery('V');
    await _tick(150);
    controller.setQuery('VPS');
    await _tick(200);
    expect(adapter.requests, isEmpty);
    await _tick(120);
    expect(adapter.requests, hasLength(1));
    expect(controller.error, isNull);
    expect(controller.isSuggesting, isFalse);
    await controller.submit();
    expect(controller.groups[NodeLocSearchType.topics], isNotEmpty);
    controller.setQuery('新');
    await _tick(320);
    await controller.submit();
    late.complete(
      _response({
        'queries': ['旧建议'],
      }),
    );
    await _tick();
    expect(controller.suggestions, isNull);
    expect(controller.isSuggesting, isFalse);
  });

  test('403、404 和网络异常保留类型，手动刷新可恢复', () async {
    for (final status in [403, 404, 0]) {
      var calls = 0;
      final adapter = _Adapter((options) async {
        if (++calls > 1) return _response(_sample());
        if (status == 0) {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          );
        }
        return _response({
          'error': {'code': 'denied'},
        }, status: status);
      });
      final controller = _controller(adapter);
      controller.setQuery('VPS');
      await controller.submit();
      expect(
        controller.error,
        status == 0
            ? isA<NodeLocTransportException>()
            : isA<NodeLocApiException>(),
      );
      expect(controller.isLoading, isFalse);
      await controller.refresh();
      expect(controller.error, isNull);
      expect(controller.groups[NodeLocSearchType.topics], isNotEmpty);
    }
  });

  test('搜索与建议共享 429 冷却，结束后不自动重放', () async {
    for (final inSuggestions in [false, true]) {
      var calls = 0;
      final adapter = _Adapter(
        (_) async => ++calls == 1
            ? ResponseBody.fromString(
                '{}',
                429,
                headers: {
                  'retry-after': ['1'],
                },
              )
            : _response(_sample()),
      );
      final controller = _controller(adapter);
      controller.setQuery('VPS');
      if (inSuggestions) {
        await _tick(320);
      } else {
        await controller.submit();
      }
      expect(controller.retryAfterSeconds, 1);
      await controller.submit();
      controller.setQuery('VPS 新');
      await _tick(400);
      expect(adapter.requests, hasLength(1));
      await _tick(700);
      expect(controller.retryAfterSeconds, 0);
      expect(adapter.requests, hasLength(1));
      await controller.submit();
      expect(adapter.requests, hasLength(2));
    }
  });

  test('切换身份立即清结果，旧账号分页不能污染匿名结果', () async {
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    session.setAccount(userId: 1, bearerToken: 'test-token');
    final late = Completer<ResponseBody>();
    final adapter = _Adapter((options) async {
      if (!options.headers.containsKey('authorization')) {
        return _response(_topics('匿名'));
      }
      return options.queryParameters['page'] == 1
          ? _response(_topics('账号', next: 2))
          : late.future;
    });
    final controller = _controller(adapter, session: session);
    controller.setQuery('VPS');
    await controller.setType(NodeLocSearchType.topics);
    await controller.submit();
    final loading = controller.loadMore();
    await _tick();
    session.setAnonymous();
    expect(controller.groups, isEmpty);
    await _tick();
    late.complete(_response(_topics('旧账号分页', id: 2, next: 3)));
    await loading;
    expect(controller.groups[NodeLocSearchType.topics]!.single.title, '匿名');
    expect(controller.hasMore, isFalse);
    expect(adapter.requests.last.queryParameters['page'], 1);
    expect(adapter.requests.last.headers, isNot(contains('authorization')));
  });

  test('释放取消防抖与进行中搜索，不再通知', () async {
    final late = Completer<ResponseBody>();
    final adapter = _Adapter((_) => late.future);
    final service = NodeLocSearchService(_transport(adapter));
    final pending = NodeLocSearchController(service);
    pending.setQuery('VPS');
    pending.dispose();
    await _tick(320);
    expect(adapter.requests, isEmpty);
    final controller = NodeLocSearchController(service);
    controller.setQuery('VPS');
    final loading = controller.submit();
    await _tick();
    controller.dispose();
    late.complete(_response(_sample()));
    await loading;
    expect(controller.groups, isEmpty);
  });
}
