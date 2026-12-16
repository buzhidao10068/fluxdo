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

ResponseBody _following(String name, bool following) => ResponseBody.fromString(
  jsonEncode({'name': name, 'following': following}),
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

  test('关注与取消关注使用编码标签名，并只接受服务端确认状态', () async {
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    session.setAccount(userId: 8, bearerToken: 'test-token');
    final adapter = _Adapter((options) async {
      expect(
        options.headers['authorization'],
        session.apiAuthorization(options.uri, session.scope),
      );
      return _following('求助 C++', options.method == 'PUT');
    });
    final transport = NodeLocApiTransport(
      acceptLanguage: 'zh-CN',
      session: session,
      adapter: adapter,
    );
    addTearDown(transport.close);
    final service = NodeLocTagsService(transport);
    expect(
      await service.setFollowing(
        '求助 C++',
        following: true,
        scope: session.scope,
      ),
      isTrue,
    );
    expect(
      await service.setFollowing(
        '求助 C++',
        following: false,
        scope: session.scope,
      ),
      isFalse,
    );
    expect(adapter.requests.map((request) => request.method), [
      'PUT',
      'DELETE',
    ]);
    expect(adapter.requests.map((request) => request.uri.path), [
      '/api/v1/tags/%E6%B1%82%E5%8A%A9%20C%2B%2B/follow',
      '/api/v1/tags/%E6%B1%82%E5%8A%A9%20C%2B%2B/follow',
    ]);
  });

  test('匿名会话不允许标签关注，错误响应不会变成成功状态', () async {
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    final adapter = _Adapter(
      (_) async => ResponseBody.fromString(
        '{"error":{"code":"forbidden","message":"无权操作"}}',
        403,
      ),
    );
    final transport = NodeLocApiTransport(
      acceptLanguage: 'zh-CN',
      session: session,
      adapter: adapter,
    );
    addTearDown(transport.close);
    final service = NodeLocTagsService(transport);
    await expectLater(
      service.setFollowing('求助', following: true, scope: session.scope),
      throwsA(isA<NodeLocStaleSessionException>()),
    );
    expect(adapter.requests, isEmpty);
    session.setAccount(userId: 8, bearerToken: 'test-token');
    await expectLater(
      service.setFollowing('求助', following: true, scope: session.scope),
      throwsA(
        isA<NodeLocApiException>().having((e) => e.statusCode, 'status', 403),
      ),
    );
  });

  test('关注响应必须包含匹配名称和布尔状态，不能推测成功', () async {
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    session.setAccount(userId: 39, bearerToken: 'f39-token');
    final responses = <Object?>[
      null,
      {'name': '求助'},
      {'name': '求助', 'following': 'true'},
      {'name': '其他标签', 'following': true},
    ];
    final adapter = _Adapter(
      (_) async =>
          ResponseBody.fromString(jsonEncode(responses.removeAt(0)), 200),
    );
    final transport = NodeLocApiTransport(
      acceptLanguage: 'zh-CN',
      session: session,
      adapter: adapter,
    );
    addTearDown(transport.close);
    final service = NodeLocTagsService(transport);
    for (var index = 0; index < 4; index++) {
      await expectLater(
        service.setFollowing('求助', following: true, scope: session.scope),
        throwsFormatException,
      );
    }
  });

  test('关注只回写端点状态，拦截重复操作，失败保留状态且可重试', () async {
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    session.setAccount(userId: 39, bearerToken: 'f39-token');
    final response = Completer<ResponseBody>();
    var writes = 0;
    final adapter = _Adapter((options) async {
      if (options.method == 'GET') return _tags('求助');
      writes++;
      if (writes == 1) return response.future;
      if (writes == 2) {
        return ResponseBody.fromString(
          '{"error":{"code":"forbidden","message":"无权操作"}}',
          403,
        );
      }
      // 请求关注，但服务器仍返回未关注，应以响应为准。
      return _following('求助', false);
    });
    final transport = NodeLocApiTransport(
      acceptLanguage: 'zh-CN',
      session: session,
      adapter: adapter,
    );
    addTearDown(transport.close);
    final controller = NodeLocTagsController(NodeLocTagsService(transport));
    addTearDown(controller.dispose);
    expect(controller.following('求助'), isNull);
    final pending = controller.setFollowing('求助', true);
    expect(controller.isFollowingPending('求助'), isTrue);
    expect(controller.following('求助'), isNull);
    await controller.setFollowing('求助', false);
    response.complete(_following('求助', true));
    await pending;
    expect(writes, 1);
    expect(controller.following('求助'), isTrue);
    expect(controller.isFollowingPending('求助'), isFalse);
    await controller.refresh();
    expect(controller.following('求助'), isTrue);
    await controller.setFollowing('求助', false);
    expect(controller.following('求助'), isTrue);
    expect(controller.followError('求助'), isA<NodeLocApiException>());
    expect(controller.isFollowingPending('求助'), isFalse);
    await controller.setFollowing('求助', true);
    expect(controller.following('求助'), isFalse);
    expect(controller.followError('求助'), isNull);
  });

  test('换号清空已确认关注和错误，取消在途操作，迟到响应不能串号', () async {
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    session.setAccount(userId: 39, bearerToken: 'f39-token');
    final response = Completer<ResponseBody>();
    final adapter = _Adapter((options) async {
      if (options.method == 'GET') return _tags('求助');
      if (options.uri.path.endsWith('/tags/pending/follow')) {
        return response.future;
      }
      if (options.uri.path.endsWith('/tags/error/follow')) {
        return ResponseBody.fromString('{}', 403);
      }
      return _following('求助', true);
    });
    final transport = NodeLocApiTransport(
      acceptLanguage: 'zh-CN',
      session: session,
      adapter: adapter,
    );
    addTearDown(transport.close);
    final controller = NodeLocTagsController(NodeLocTagsService(transport));
    addTearDown(controller.dispose);
    await controller.setFollowing('求助', true);
    await controller.setFollowing('error', true);
    final pending = controller.setFollowing('pending', true);
    await Future<void>.delayed(Duration.zero);
    session.setAccount(userId: 40, bearerToken: 'f40-token');
    expect(controller.following('求助'), isNull);
    expect(controller.followError('error'), isNull);
    expect(controller.isFollowingPending('pending'), isFalse);
    response.complete(_following('pending', true));
    await pending;
    expect(controller.following('pending'), isNull);
    expect(controller.followError('pending'), isNull);
    session.setAnonymous();
    final requests = adapter.requests.length;
    await controller.setFollowing('求助', true);
    expect(controller.canFollow, isFalse);
    expect(adapter.requests, hasLength(requests));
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
