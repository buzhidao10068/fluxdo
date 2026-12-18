import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_topic.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_topics_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_topics_service.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_users_service.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);

  final Future<ResponseBody> Function(RequestOptions options) respond;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body, [
    Future<void>? cancelFuture,
  ]) => respond(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _page(List<Map<String, Object?>> topics, [String? cursor]) =>
    ResponseBody.fromString(
      jsonEncode({'topics': topics, 'next_cursor': cursor}),
      200,
    );

ResponseBody _offsetPage(List<Map<String, Object?>> topics, int? offset) =>
    ResponseBody.fromString(
      jsonEncode({
        'topics': topics,
        'next_offset': offset,
        // 即使响应同时携带游标，热门和上升也只能使用偏移。
        'next_cursor': 'unused-cursor',
      }),
      200,
    );

NodeLocApiTransport _transport(
  Future<ResponseBody> Function(RequestOptions options) respond,
) => NodeLocApiTransport(
  apiBaseUrl: 'https://www.nodeloc.com/api/v1',
  acceptLanguage: 'zh-CN',
  adapter: _Adapter(respond),
);

void main() {
  test('屏蔽关系变化刷新现有列表并丢弃旧分页游标', () async {
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 1, bearerToken: 'account-a');
    final requests = <RequestOptions>[];
    var blocked = false;
    final transport = NodeLocApiTransport(
      acceptLanguage: 'zh',
      session: session,
      adapter: _Adapter((options) async {
        requests.add(options);
        if (options.uri.path.endsWith('/block')) {
          blocked = true;
          return ResponseBody.fromString('', 204);
        }
        if (options.uri.path.endsWith('/topics')) {
          return _page([
            if (!blocked) {'id': 1},
            {'id': 2},
          ], blocked ? 'fresh-cursor' : 'stale-cursor');
        }
        throw StateError('Unexpected request ${options.uri.path}');
      }),
    );
    final topics = NodeLocTopicsController(NodeLocTopicsService(transport));
    addTearDown(session.dispose);
    addTearDown(transport.close);
    addTearDown(topics.dispose);

    await topics.refresh();
    expect(topics.topics.map((topic) => topic.id), [1, 2]);
    final refreshed = Completer<void>();
    topics.addListener(() {
      if (!topics.isLoading &&
          topics.topics.length == 1 &&
          !refreshed.isCompleted) {
        refreshed.complete();
      }
    });
    await NodeLocUsersService(transport)
        .setBlocked('target', true, scope: session.scope);
    await refreshed.future;
    expect(topics.topics.map((topic) => topic.id), [2]);
    expect(topics.hasMore, isTrue);
    await topics.loadMore();
    expect(requests.last.uri.queryParameters['cursor'], 'fresh-cursor');
    expect(topics.topics.map((topic) => topic.id), [2]);
  });

  test('偏移只接受非负整数，缺省和 null 表示末页', () {
    for (final offset in <Object>[-1, 1.5, '30', true, [], {}]) {
      expect(
        () => NodeLocTopicPage.fromJson({'topics': [], 'next_offset': offset}),
        throwsFormatException,
      );
    }
    for (final offset in [0, 30, null]) {
      expect(
        NodeLocTopicPage.fromJson({'topics': [], 'next_offset': offset})
            .nextOffset,
        offset,
      );
    }
    expect(NodeLocTopicPage.fromJson({'topics': []}).nextOffset, isNull);
  });

  test('偏好只恢复已开放的排序', () {
    expect(NodeLocTopicSort.fromString('fresh'), NodeLocTopicSort.fresh);
    for (final value in ['hot', 'rising', 'unknown', null]) {
      expect(NodeLocTopicSort.fromString(value), NodeLocTopicSort.activity);
    }
  });

  for (final sort in NodeLocTopicSort.values) {
    test('${sort.name} 服务仅发送对应的分页参数', () async {
      final requests = <RequestOptions>[];
      final transport = _transport((options) async {
        requests.add(options);
        return _offsetPage([], null);
      });
      addTearDown(transport.close);
      await NodeLocTopicsService(transport).list(
        sort: sort,
        cursor: 'opaque +/=',
        offset: 37,
        node: 'vps',
        tag: 'C++ / 中文&?',
      );
      expect(requests.single.uri.queryParameters, {
        'sort': ?sort.queryValue,
        'node': 'vps',
        'tag': 'C++ / 中文&?',
        if (sort.usesOffset) 'offset': '37' else 'cursor': 'opaque +/=',
      });
    });
    if (!sort.usesOffset) continue;

    test('${sort.name} 保留服务端顺序、筛选和偏移，跨页重复项更新并去重', () async {
      final requests = <RequestOptions>[];
      final transport = _transport((options) async {
        requests.add(options);
        return switch (requests.length) {
          1 => _offsetPage([
            {'id': 2},
            {'id': 1},
          ], 37),
          2 => _offsetPage([
            {'id': 1, 'title': '更新标题'},
            {'id': 3},
          ], 65),
          // 全页重复仍按服务端给出的偏移推进。
          3 => _offsetPage([
            {'id': 3},
          ], 90),
          _ => _offsetPage([
            {'id': 4},
          ], null),
        };
      });
      addTearDown(transport.close);
      final controller = NodeLocTopicsController(
        NodeLocTopicsService(transport),
        sort: sort,
        node: 'vps',
        tag: 'C++ / 中文&?',
      );
      addTearDown(controller.dispose);
      await controller.refresh();
      await controller.loadMore();
      await controller.loadMore();
      await controller.loadMore();
      await controller.loadMore();
      expect(controller.topics.map((topic) => topic.id), [2, 1, 3, 4]);
      expect(controller.topics[1].title, '更新标题');
      expect(controller.hasMore, isFalse);
      expect(requests.map((request) => request.uri.queryParameters), [
        for (final offset in [null, 37, 65, 90])
          {
            'sort': sort.name,
            'node': 'vps',
            'tag': 'C++ / 中文&?',
            'offset': ?offset?.toString(),
          },
      ]);
    });

    for (final next in [null, 0, 9, 10]) {
      test('${sort.name} 下一偏移 $next 停止分页，避免回退与重复请求', () async {
        var calls = 0;
        final transport = _transport((options) async {
          calls++;
          return _offsetPage([
            {'id': calls},
          ], calls == 1 ? 10 : next);
        });
        addTearDown(transport.close);
        final controller = NodeLocTopicsController(
          NodeLocTopicsService(transport),
          sort: sort,
        );
        addTearDown(controller.dispose);
        await controller.refresh();
        await controller.loadMore();
        await controller.loadMore();
        expect(calls, 2);
        expect(controller.hasMore, isFalse);
        expect(controller.topics.map((topic) => topic.id), [1, 2]);
      });
    }

    test('${sort.name} 首屏和分页错误可重试，刷新从首屏开始', () async {
      final requests = <RequestOptions>[];
      final transport = _transport((options) async {
        requests.add(options);
        return switch (requests.length) {
          1 || 3 => ResponseBody.fromString('unavailable', 503),
          2 => _offsetPage([
            {'id': 1},
          ], 30),
          _ => _offsetPage([
            {'id': 2},
          ], null),
        };
      });
      addTearDown(transport.close);
      final controller = NodeLocTopicsController(
        NodeLocTopicsService(transport),
        sort: sort,
        node: 'vps',
        tag: '优惠',
      );
      addTearDown(controller.dispose);
      await controller.refresh();
      expect(controller.initialFailed, isTrue);
      await controller.refresh();
      expect(controller.initialFailed, isFalse);
      await controller.loadMore();
      expect(controller.loadMoreFailed, isTrue);
      expect(controller.topics.single.id, 1);
      expect(controller.hasMore, isTrue);
      await controller.loadMore();
      expect(controller.loadMoreFailed, isFalse);
      expect(controller.topics.map((topic) => topic.id), [1, 2]);
      await controller.refresh();
      expect(requests.map((request) => request.uri.queryParameters), [
        for (final offset in [null, null, 30, 30, null])
          {
            'sort': sort.name,
            'node': 'vps',
            'tag': '优惠',
            'offset': ?offset?.toString(),
          },
      ]);
    });

    test('${sort.name} 退出账号重置偏移，迟到分页不能污染匿名列表', () async {
      final session = NodeLocSession(NodeLocSiteConfig.production);
      addTearDown(session.dispose);
      session.setAccount(userId: 1, bearerToken: 'test-account');
      final oldStarted = Completer<void>();
      final oldResponse = Completer<ResponseBody>();
      final anonymousLoaded = Completer<void>();
      final requests = <RequestOptions>[];
      final transport = NodeLocApiTransport(
        acceptLanguage: 'zh-CN',
        session: session,
        adapter: _Adapter((options) async {
          requests.add(options);
          if (options.queryParameters['offset'] == 30) {
            oldStarted.complete();
            return oldResponse.future;
          }
          return options.headers.containsKey('authorization')
              ? _offsetPage([
                  {'id': 1},
                ], 30)
              : _offsetPage([
                  {'id': 3},
                ], null);
        }),
      );
      addTearDown(transport.close);
      final controller = NodeLocTopicsController(
        NodeLocTopicsService(transport),
        sort: sort,
        node: 'vps',
        tag: '优惠',
      );
      addTearDown(controller.dispose);
      controller.addListener(() {
        if (!controller.isLoading &&
            controller.topics.firstOrNull?.id == 3 &&
            !anonymousLoaded.isCompleted) {
          anonymousLoaded.complete();
        }
      });

      await controller.refresh();
      final oldLoad = controller.loadMore();
      await oldStarted.future;
      session.setAnonymous();
      expect(controller.topics, isEmpty);
      expect(controller.hasMore, isFalse);
      await anonymousLoaded.future;
      oldResponse.complete(
        _offsetPage([
          {'id': 2},
        ], 90),
      );
      await oldLoad;
      expect(controller.topics.single.id, 3);
      expect(controller.hasMore, isFalse);
      expect(controller.sort, sort);
      expect(requests.last.headers, isNot(contains('authorization')));
      expect(requests.map((request) => request.uri.queryParameters), [
        for (final offset in [null, 30, null])
          {
            'sort': sort.name,
            'node': 'vps',
            'tag': '优惠',
            'offset': ?offset?.toString(),
          },
      ]);
    });
  }

  for (final oldSort in NodeLocTopicSort.values) {
    final nextSort = oldSort.usesOffset
        ? NodeLocTopicSort.fresh
        : NodeLocTopicSort.hot;
    for (final oldIsPagination in [false, true]) {
      test(
        '${oldSort.name} 切换 ${nextSort.name} 废弃迟到${oldIsPagination ? '分页' : '首屏'}',
        () async {
          final started = Completer<void>();
          final response = Completer<ResponseBody>();
          final requests = <RequestOptions>[];
          final transport = _transport((options) async {
            requests.add(options);
            if (options.queryParameters['sort'] == nextSort.queryValue) {
              return nextSort.usesOffset
                  ? _offsetPage([
                      {'id': 3},
                    ], 75)
                  : _page([
                      {'id': 3},
                    ], 'new-next');
            }
            if (oldIsPagination && requests.length == 1) {
              return oldSort.usesOffset
                  ? _offsetPage([
                      {'id': 1},
                    ], 30)
                  : _page([
                      {'id': 1},
                    ], 'old-next');
            }
            started.complete();
            return response.future;
          });
          addTearDown(transport.close);
          final controller = NodeLocTopicsController(
            NodeLocTopicsService(transport),
            sort: oldSort,
          );
          addTearDown(controller.dispose);
          if (oldIsPagination) await controller.refresh();
          final oldLoad = oldIsPagination
              ? controller.loadMore()
              : controller.refresh();
          await started.future;
          await controller.loadMore();
          expect(requests.length, oldIsPagination ? 2 : 1);
          final switched = controller.setSort(nextSort);
          expect(controller.topics, isEmpty);
          expect(controller.hasMore, isFalse);
          await switched;
          response.complete(
            _offsetPage([
              {'id': 2},
            ], 999),
          );
          await oldLoad;
          expect(controller.topics.single.id, 3);
          await controller.loadMore();
          expect(requests.last.uri.queryParameters, {
            'sort': nextSort.queryValue,
            if (nextSort.usesOffset) 'offset': '75' else 'cursor': 'new-next',
          });
        },
      );
    }
  }

  test('热门列表切换节点、标签和上升排序均重置偏移并保留其余筛选', () async {
    final requests = <RequestOptions>[];
    final transport = _transport((options) async {
      requests.add(options);
      return _offsetPage([
        {'id': requests.length},
      ], 30);
    });
    addTearDown(transport.close);
    final controller = NodeLocTopicsController(
      NodeLocTopicsService(transport),
      sort: NodeLocTopicSort.hot,
      node: 'vps',
      tag: '优惠',
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    await controller.loadMore();
    await controller.setNode('cloud');
    await controller.setTag('测评');
    await controller.setSort(NodeLocTopicSort.rising);
    await controller.setNode(null);
    await controller.setTag(null);
    expect(controller.topics.single.id, 7);
    expect(requests.map((request) => request.uri.queryParameters), [
      {'sort': 'hot', 'node': 'vps', 'tag': '优惠'},
      {'sort': 'hot', 'node': 'vps', 'tag': '优惠', 'offset': '30'},
      {'sort': 'hot', 'node': 'cloud', 'tag': '优惠'},
      {'sort': 'hot', 'node': 'cloud', 'tag': '测评'},
      {'sort': 'rising', 'node': 'cloud', 'tag': '测评'},
      {'sort': 'rising', 'tag': '测评'},
      {'sort': 'rising'},
    ]);
  });

  test('单标签原样编码，节点、排序和分页保持筛选，清标签省略参数', () async {
    final requests = <RequestOptions>[];
    final transport = _transport((options) async {
      requests.add(options);
      return _page([
        {'id': requests.length},
      ], 'next +/=');
    });
    addTearDown(transport.close);
    final controller = NodeLocTopicsController(
      NodeLocTopicsService(transport),
      sort: NodeLocTopicSort.fresh,
      node: 'vps',
      tag: 'C++ / 中文&?',
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    await controller.loadMore();
    expect(controller.topics.map((topic) => topic.id), [1, 2]);
    await controller.setTag('优惠');
    expect(controller.topics.single.id, 3);
    await controller.setTag('优惠');
    expect(requests, hasLength(3));
    await controller.refresh();
    await controller.setTag(null);
    expect(controller.tag, isNull);
    expect(controller.topics.single.id, 5);
    expect(requests.map((request) => request.uri.queryParameters), [
      {'sort': 'fresh', 'node': 'vps', 'tag': 'C++ / 中文&?'},
      {
        'sort': 'fresh',
        'node': 'vps',
        'tag': 'C++ / 中文&?',
        'cursor': 'next +/=',
      },
      {'sort': 'fresh', 'node': 'vps', 'tag': '优惠'},
      {'sort': 'fresh', 'node': 'vps', 'tag': '优惠'},
      {'sort': 'fresh', 'node': 'vps'},
    ]);
  });

  for (final oldIsPagination in [false, true]) {
    test('切换标签废弃旧${oldIsPagination ? '分页' : '首屏'}结果和游标', () async {
      final started = Completer<void>();
      final response = Completer<ResponseBody>();
      var calls = 0;
      final transport = _transport((options) async {
        calls++;
        if (options.uri.queryParameters['tag'] == '新标签') {
          return _page([
            {'id': 3},
          ], 'new-next');
        }
        if (oldIsPagination && calls == 1) {
          return _page([
            {'id': 1},
          ], 'old-next');
        }
        started.complete();
        return response.future;
      });
      addTearDown(transport.close);
      final controller = NodeLocTopicsController(
        NodeLocTopicsService(transport),
        tag: '旧标签',
      );
      addTearDown(controller.dispose);
      if (oldIsPagination) await controller.refresh();
      final oldLoad = oldIsPagination
          ? controller.loadMore()
          : controller.refresh();
      await started.future;
      final changed = controller.setTag('新标签');
      expect(controller.topics, isEmpty);
      expect(controller.hasMore, isFalse);
      await changed;
      response.complete(
        _page([
          {'id': 2},
        ], 'stale-next'),
      );
      await oldLoad;
      expect(controller.topics.single.id, 3);
      expect(controller.tag, '新标签');
      expect(controller.hasMore, isTrue);
      expect(controller.error, isNull);
    });
  }

  test('标签列表首屏和分页错误重试保持筛选，切换节点和排序保留标签', () async {
    final requests = <RequestOptions>[];
    final transport = _transport((options) async {
      requests.add(options);
      return requests.length == 1 || requests.length == 3
          ? ResponseBody.fromString('unavailable', 503)
          : _page([
              {'id': requests.length},
            ], 'next');
    });
    addTearDown(transport.close);
    final controller = NodeLocTopicsController(
      NodeLocTopicsService(transport),
      tag: '优惠',
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(controller.initialFailed, isTrue);
    await controller.refresh();
    await controller.loadMore();
    expect(controller.loadMoreFailed, isTrue);
    await controller.loadMore();
    expect(controller.topics.map((topic) => topic.id), [2, 4]);
    await controller.setNode('vps');
    await controller.setSort(NodeLocTopicSort.fresh);
    expect(requests.map((request) => request.uri.queryParameters), [
      {'tag': '优惠'},
      {'tag': '优惠'},
      {'tag': '优惠', 'cursor': 'next'},
      {'tag': '优惠', 'cursor': 'next'},
      {'node': 'vps', 'tag': '优惠'},
      {'sort': 'fresh', 'node': 'vps', 'tag': '优惠'},
    ]);
  });

  test('真实列表字段投影到卡片，保留作者、节点和活动时间', () {
    final topic = NodeLocTopic.fromJson({
      'id': 120571,
      'title': '有一个vps想出手了, 有想要的嘛',
      'excerpt': '在 cloudcone 买的 VPS',
      'node_slug': 'vps',
      'node_name': 'VPS',
      'author': 'Trevor_Philips',
      'author_id': 58315,
      'author_avatar': 'https://static.nodeloc.com/original/avatar.jpg',
      'reply_count': 4,
      'views': 96,
      'created_at': '2026-12-03T17:07:29.218741+08:00',
      'last_posted_at': '2026-12-03T19:51:16.958032+08:00',
      'tags': ['vps'],
      'closed': false,
      'pinned': true,
      'unread_count': 2,
      'last_read_post_number': 3,
    });
    final card = topic.toCardTopic();

    expect(topic.nodeSlug, 'vps');
    expect(topic.nodeName, 'VPS');
    expect(card.id, 120571);
    expect(card.title, topic.title);
    expect(card.excerpt, '在 cloudcone 买的 VPS');
    expect(card.replyCount, 4);
    expect(card.postsCount, 5);
    expect(card.views, 96);
    expect(card.posters.single.userId, 58315);
    expect(card.posters.single.user?.displayName, 'Trevor_Philips');
    expect(
      card.posters.single.user?.getAvatarUrl(),
      'https://static.nodeloc.com/original/avatar.jpg',
    );
    expect(
      card.createdAt?.toUtc(),
      DateTime.utc(2026, 12, 3, 9, 7, 29, 218, 741),
    );
    expect(
      card.lastPostedAt?.toUtc(),
      DateTime.utc(2026, 12, 3, 11, 51, 16, 958, 32),
    );
    expect(card.tags.single.name, 'vps');
    expect(card.pinned, isTrue);
    expect(card.unread, 2);
    expect(card.lastReadPostNumber, 3);
  });

  test('可选字段缺失、空值或类型异常时安全降级，活动时间回退创建时间', () {
    final topic = NodeLocTopic.fromJson({
      'id': 1,
      'title': null,
      'author_avatar': null,
      'author': 7,
      'reply_count': -1,
      'views': '9',
      'tags': ['vps', null, 2],
      'created_at': '2026-12-03T17:07:29+08:00',
      'last_posted_at': 'invalid',
      'unread_count': null,
    });
    final card = topic.toCardTopic();
    expect(topic.title, '');
    expect(topic.author, isNull);
    expect(topic.authorAvatar, isNull);
    expect(topic.replyCount, 0);
    expect(topic.views, 0);
    expect(topic.tags, ['vps']);
    expect(card.lastPostedAt, topic.createdAt);
    expect(card.posters.single.user?.getAvatarUrl(), '');
    expect(card.unread, 0);
    expect(NodeLocTopic.fromJson({'id': 2}).toCardTopic().lastPostedAt, isNull);
  });

  test('无效话题身份、列表信封和游标类型报告解析错误', () {
    for (final json in <Object?>[
      null,
      {},
      {'topics': null},
      {
        'topics': [1],
      },
      {
        'topics': [
          {'id': '1'},
        ],
      },
      {
        'topics': [
          {'id': 0},
        ],
      },
      {'topics': [], 'next_cursor': 7},
    ]) {
      expect(() => NodeLocTopicPage.fromJson(json), throwsFormatException);
    }
    expect(NodeLocTopicPage.fromJson({'topics': []}).nextCursor, isNull);
  });

  test('默认排序不传排序或页码，仅原样透传返回游标，按 ID 保序去重', () async {
    final requests = <RequestOptions>[];
    final transport = _transport((options) async {
      requests.add(options);
      return requests.length == 1
          ? _page([
              {'id': 2, 'title': '先返回'},
              {'id': 1, 'title': '后返回'},
            ], 'opaque +/cursor==')
          : _page([
              {'id': 1, 'title': '更新标题'},
              {'id': 3, 'title': '下一页'},
            ], 'opaque +/cursor==');
    });
    addTearDown(transport.close);
    final controller = NodeLocTopicsController(NodeLocTopicsService(transport));
    addTearDown(controller.dispose);

    await controller.refresh();
    await controller.loadMore();
    await controller.loadMore();

    expect(requests.map((request) => request.method), ['GET', 'GET']);
    expect(requests.map((request) => request.uri.path).toSet(), {
      '/api/v1/topics',
    });
    expect(requests.map((request) => request.uri.queryParameters), [
      <String, String>{},
      {'cursor': 'opaque +/cursor=='},
    ]);
    expect(controller.topics.map((topic) => topic.id), [2, 1, 3]);
    expect(controller.topics[1].title, '更新标题');
    expect(controller.hasMore, isFalse);
  });

  test('fresh 排序切换清空状态，首屏和后续分页保持排序与服务端游标', () async {
    final requests = <RequestOptions>[];
    final transport = _transport((options) async {
      requests.add(options);
      return requests.length == 1
          ? _page([
              {'id': 1},
            ], 'activity-next')
          : requests.length == 2
          ? _page([
              {'id': 2},
            ], 'fresh-next')
          : _page([
              {'id': 3},
            ]);
    });
    addTearDown(transport.close);
    final controller = NodeLocTopicsController(NodeLocTopicsService(transport));
    addTearDown(controller.dispose);

    await controller.refresh();
    await controller.setSort(NodeLocTopicSort.fresh);
    expect(controller.topics.map((topic) => topic.id), [2]);
    await controller.loadMore();

    expect(requests.map((request) => request.uri.queryParameters), [
      <String, String>{},
      {'sort': 'fresh'},
      {'sort': 'fresh', 'cursor': 'fresh-next'},
    ]);
    expect(controller.topics.map((topic) => topic.id), [2, 3]);
    expect(controller.sort, NodeLocTopicSort.fresh);
  });

  test('节点筛选切换与清除会重置结果，分页沿用当前 slug 和排序', () async {
    final requests = <RequestOptions>[];
    final transport = _transport((options) async {
      requests.add(options);
      return switch (requests.length) {
        1 => _page([
          {'id': 1},
        ], 'all-next'),
        3 => _page([
          {'id': 2},
        ], 'vps-next'),
        4 => _page([
          {'id': 3},
        ]),
        _ => _page([
          {'id': 4},
        ]),
      };
    });
    addTearDown(transport.close);
    final controller = NodeLocTopicsController(NodeLocTopicsService(transport));
    addTearDown(controller.dispose);

    await controller.refresh();
    await controller.setSort(NodeLocTopicSort.fresh);
    await controller.setNode('vps');
    await controller.loadMore();
    await controller.setNode(null);

    expect(requests.map((request) => request.uri.queryParameters), [
      <String, String>{},
      {'sort': 'fresh'},
      {'sort': 'fresh', 'node': 'vps'},
      {'sort': 'fresh', 'node': 'vps', 'cursor': 'vps-next'},
      {'sort': 'fresh'},
    ]);
    expect(controller.topics.single.id, 4);
    expect(controller.node, isNull);
    expect(controller.hasMore, isFalse);
  });

  test('切换和清除节点废弃旧首屏与分页，刷新和分页只使用当前节点游标', () async {
    for (final oldIsPagination in [false, true]) {
      for (final nextNode in ['cloud', null]) {
        final oldStarted = Completer<void>();
        final oldResponse = Completer<ResponseBody>();
        final requests = <RequestOptions>[];
        final transport = _transport((options) async {
          requests.add(options);
          if (oldIsPagination && requests.length == 1) {
            return _page([
              {'id': 1},
            ], 'vps-next');
          }
          if (requests.length == (oldIsPagination ? 2 : 1)) {
            oldStarted.complete();
            return oldResponse.future;
          }
          return _page([
            {'id': 3},
          ], 'current-next');
        });
        addTearDown(transport.close);
        final controller = NodeLocTopicsController(
          NodeLocTopicsService(transport),
          sort: NodeLocTopicSort.fresh,
          node: 'vps',
        );
        addTearDown(controller.dispose);
        if (oldIsPagination) await controller.refresh();
        final oldLoad = oldIsPagination
            ? controller.loadMore()
            : controller.refresh();
        await oldStarted.future;
        final identity = controller.identity;
        final switched = controller.setNode(nextNode);
        expect(controller.topics, isEmpty);
        expect(controller.hasMore, isFalse);
        expect(controller.identity, isNot(same(identity)));
        await switched;
        oldResponse.complete(
          _page([
            {'id': 2},
          ], 'stale-next'),
        );
        await oldLoad;
        expect(controller.topics.map((topic) => topic.id), [3]);
        expect(controller.node, nextNode);
        await controller.loadMore();
        expect(requests.last.uri.queryParameters, {
          'sort': 'fresh',
          'node': ?nextNode,
          'cursor': 'current-next',
        });
        await controller.refresh();
        expect(requests.last.uri.queryParameters, {
          'sort': 'fresh',
          'node': ?nextNode,
        });
      }
    }
  });

  test('切换排序后迟到首屏与分页响应都不能污染新排序结果', () async {
    for (final oldIsPagination in [false, true]) {
      final oldStarted = Completer<void>();
      final oldResponse = Completer<ResponseBody>();
      var calls = 0;
      final transport = _transport((options) async {
        calls++;
        if (oldIsPagination && calls == 1) {
          return _page([
            {'id': 1},
          ], 'activity-next');
        }
        if (calls == (oldIsPagination ? 2 : 1)) {
          oldStarted.complete();
          return oldResponse.future;
        }
        return _page([
          {'id': 3},
        ], 'fresh-next');
      });
      addTearDown(transport.close);
      final controller = NodeLocTopicsController(
        NodeLocTopicsService(transport),
      );
      addTearDown(controller.dispose);
      if (oldIsPagination) await controller.refresh();
      final oldLoad = oldIsPagination
          ? controller.loadMore()
          : controller.refresh();
      await oldStarted.future;
      final switched = controller.setSort(NodeLocTopicSort.fresh);
      await switched;
      oldResponse.complete(
        _page([
          {'id': 2},
        ], 'stale-next'),
      );
      await oldLoad;
      expect(controller.topics.map((topic) => topic.id), [3]);
      expect(controller.sort, NodeLocTopicSort.fresh);
      expect(controller.hasMore, isTrue);
    }
  });

  test('同一排序的刷新与重试保留 fresh 参数', () async {
    final requests = <RequestOptions>[];
    final transport = _transport((options) async {
      requests.add(options);
      return requests.length == 1
          ? ResponseBody.fromString('unavailable', 503)
          : _page([
              {'id': 1},
            ], 'next');
    });
    addTearDown(transport.close);
    final controller = NodeLocTopicsController(
      NodeLocTopicsService(transport),
      sort: NodeLocTopicSort.fresh,
    );
    addTearDown(controller.dispose);

    await controller.refresh();
    expect(controller.initialFailed, isTrue);
    await controller.refresh();

    expect(requests, hasLength(2));
    expect(
      requests.map((request) => request.uri.queryParameters),
      everyElement({'sort': 'fresh'}),
    );
    expect(controller.sort, NodeLocTopicSort.fresh);
  });

  test('fresh 分页失败重试保留排序和服务端游标', () async {
    final requests = <RequestOptions>[];
    final transport = _transport((options) async {
      requests.add(options);
      return switch (requests.length) {
        1 => _page([
          {'id': 1},
        ], 'fresh-next'),
        2 => ResponseBody.fromString('unavailable', 503),
        _ => _page([
          {'id': 2},
        ]),
      };
    });
    addTearDown(transport.close);
    final controller = NodeLocTopicsController(
      NodeLocTopicsService(transport),
      sort: NodeLocTopicSort.fresh,
    );
    addTearDown(controller.dispose);

    await controller.refresh();
    await controller.loadMore();
    expect(controller.loadMoreFailed, isTrue);
    expect(controller.topics.map((topic) => topic.id), [1]);
    await controller.loadMore();

    expect(requests.map((request) => request.uri.queryParameters), [
      {'sort': 'fresh'},
      {'sort': 'fresh', 'cursor': 'fresh-next'},
      {'sort': 'fresh', 'cursor': 'fresh-next'},
    ]);
    expect(controller.topics.map((topic) => topic.id), [1, 2]);
    expect(controller.sort, NodeLocTopicSort.fresh);
  });

  test('首屏失败可刷新，分页失败保留列表与游标以供重试', () async {
    var calls = 0;
    final transport = _transport((_) async {
      calls++;
      if (calls == 1 || calls == 3) {
        return ResponseBody.fromString('unavailable', 503);
      }
      return calls == 2
          ? _page([
              {'id': 1},
            ], 'next')
          : _page([
              {'id': 2},
            ], '');
    });
    addTearDown(transport.close);
    final controller = NodeLocTopicsController(NodeLocTopicsService(transport));
    addTearDown(controller.dispose);

    await controller.refresh();
    expect(controller.initialFailed, isTrue);
    expect(controller.isLoading, isFalse);
    await controller.refresh();
    expect(controller.initialFailed, isFalse);
    await controller.loadMore();
    expect(controller.loadMoreFailed, isTrue);
    expect(controller.topics.single.id, 1);
    expect(controller.hasMore, isTrue);
    await controller.loadMore();
    expect(controller.loadMoreFailed, isFalse);
    expect(controller.topics.map((topic) => topic.id), [1, 2]);
    expect(controller.hasMore, isFalse);
  });

  for (final oldIsPagination in [false, true]) {
    test('刷新废弃旧${oldIsPagination ? '分页' : '首屏'}请求并禁止重复分页', () async {
      final oldStarted = Completer<void>();
      final oldResponse = Completer<ResponseBody>();
      var calls = 0;
      final transport = _transport((options) async {
        calls++;
        if (oldIsPagination && calls == 1) {
          return _page([
            {'id': 1},
          ], 'old-next');
        }
        if (calls == (oldIsPagination ? 2 : 1)) {
          oldStarted.complete();
          return oldResponse.future;
        }
        return _page([
          {'id': 3},
        ], 'new-next');
      });
      addTearDown(transport.close);
      final controller = NodeLocTopicsController(
        NodeLocTopicsService(transport),
      );
      addTearDown(controller.dispose);
      if (oldIsPagination) await controller.refresh();
      final oldLoad = oldIsPagination
          ? controller.loadMore()
          : controller.refresh();
      await oldStarted.future;
      await controller.loadMore();
      expect(calls, oldIsPagination ? 2 : 1);
      final identity = controller.identity;
      final refresh = controller.refresh();
      expect(controller.topics, isEmpty);
      expect(controller.hasMore, isFalse);
      expect(controller.identity, isNot(same(identity)));
      await refresh;
      oldResponse.complete(
        _page([
          {'id': 2},
        ], 'stale-next'),
      );
      await oldLoad;
      expect(controller.topics.single.id, 3);
      expect(controller.hasMore, isTrue);
      expect(controller.isLoading, isFalse);
    });
  }

  test('切换账号立即清除旧话题和游标，迟到分页不能污染匿名列表', () async {
    final session = NodeLocSession(NodeLocSiteConfig.production);
    addTearDown(session.dispose);
    session.setAccount(userId: 1, bearerToken: 'test-account');
    final oldStarted = Completer<void>();
    final oldResponse = Completer<ResponseBody>();
    final anonymousLoaded = Completer<void>();
    final requests = <RequestOptions>[];
    final transport = NodeLocApiTransport(
      acceptLanguage: 'zh-CN',
      session: session,
      adapter: _Adapter((options) async {
        requests.add(options);
        if (options.uri.queryParameters['cursor'] == 'member-next') {
          oldStarted.complete();
          return oldResponse.future;
        }
        return options.headers.containsKey('authorization')
            ? _page([
                {'id': 1},
              ], 'member-next')
            : _page([
                {'id': 3},
              ]);
      }),
    );
    addTearDown(transport.close);
    final controller = NodeLocTopicsController(NodeLocTopicsService(transport));
    addTearDown(controller.dispose);
    controller.addListener(() {
      if (!controller.isLoading &&
          controller.topics.firstOrNull?.id == 3 &&
          !anonymousLoaded.isCompleted) {
        anonymousLoaded.complete();
      }
    });

    await controller.refresh();
    final oldLoad = controller.loadMore();
    await oldStarted.future;
    session.setAnonymous();
    expect(controller.topics, isEmpty);
    expect(controller.hasMore, isFalse);
    await anonymousLoaded.future;
    oldResponse.complete(
      _page([
        {'id': 2},
      ], 'stale-next'),
    );
    await oldLoad;
    expect(controller.topics.single.id, 3);
    expect(controller.hasMore, isFalse);
    expect(requests.last.headers, isNot(contains('authorization')));
    expect(requests.last.uri.queryParameters, isEmpty);
  });
}
