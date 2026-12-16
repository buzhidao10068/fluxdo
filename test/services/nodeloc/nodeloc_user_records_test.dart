import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_user_records.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_user_records_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_users_service.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);
  final Future<ResponseBody> Function(RequestOptions) respond;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body, [
    Future<void>? cancelFuture,
  ]) => respond(options);
  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object value, {int status = 200}) =>
    ResponseBody.fromString(jsonEncode(value), status);

// 用户提供的三条真实评论保留记录身份、导航及时间字段。
final _posts = [
  {
    'id': 1108605,
    'topic_id': 122367,
    'post_number': 2,
    'topic_title': '主题采纳测试',
    'node_name': '测试用节点',
    'excerpt': '测试',
    'created_at': '2026-12-15T16:15:06.17653+08:00',
  },
  {
    'id': 1103322,
    'topic_id': 120850,
    'post_number': 4,
    'topic_title': '帖子 HTML 渲染测试',
    'node_name': '测试用节点',
    'excerpt': '测试',
    'created_at': '2026-12-12T09:31:39.697594+08:00',
  },
  {
    'id': 1103320,
    'topic_id': 120850,
    'post_number': 3,
    'topic_title': '帖子 HTML 渲染测试',
    'node_name': '测试用节点',
    'excerpt': '测试',
    'created_at': '2026-12-12T09:31:03.686767+08:00',
  },
];

void main() {
  test('真实非空投票记录保留帖子与主题身份，并按返回偏移继续加载', () async {
    // 从维护者提供的响应选取首条，保留原始字段与分页值。
    final sample = {
      'items': [
        {
          'id': 1109105,
          'topic_id': 122438,
          'post_number': 1,
          'is_topic': true,
          'topic_title': '每月免费拿域名福利来了，本月福利多多',
          'node_slug': 'yunamo',
          'node_name': 'yunamo',
          'author': 'James',
          'reply_count': 67,
          'vote_score': 104,
          'viewer_vote': 1,
          'viewer_saved': false,
          'is_topic_author': true,
          'image_url': 'https://static.nodeloc.com/thumb/small/81/810eac293deb1c12b8c67788c8d1a19836c1b2e7.png',
          'adult': false,
          'on_profile': false,
          'is_repost': false,
          'created_at': '2026-12-15T22:40:06.603714+08:00',
        },
      ],
      'next_offset': 20,
      'private': false,
    };
    final requests = <RequestOptions>[];
    final transport = NodeLocApiTransport(
      apiBaseUrl: 'https://www.nodeloc.com/api/v1',
      acceptLanguage: 'zh',
      adapter: _Adapter((options) async {
        requests.add(options);
        return _json(
          requests.length == 1
              ? sample
              : {'items': [], 'next_offset': null, 'private': false},
        );
      }),
    );
    addTearDown(transport.close);
    final controller = NodeLocUserRecordsController(
      NodeLocUsersService(transport),
      'reader',
      NodeLocUserRecordKind.voted,
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(controller.error, isNull);
    expect(controller.isPrivate, isFalse);
    final record = controller.items.single;
    expect(record.id, 1109105);
    expect(record.topicId, 122438);
    expect(record.postNumber, 1);
    expect(record.isTopic, isTrue);
    expect(record.title, '每月免费拿域名福利来了，本月福利多多');
    expect(record.nodeName, 'yunamo');
    expect(record.excerpt, isNull);
    expect(
      record.createdAt!.toUtc(),
      DateTime.utc(2026, 12, 15, 14, 40, 6, 603, 714),
    );
    expect(controller.hasMore, isTrue);
    await controller.loadMore();
    expect(requests.last.uri.path, '/api/v1/users/reader/voted');
    expect(requests.last.queryParameters, {'offset': 20});
    expect(controller.error, isNull);
    expect(controller.items, hasLength(1));
    expect(controller.hasMore, isFalse);
  });

  test('真实非空主题使用主题 id、创建时间及不透明游标，允许空摘要', () async {
    // 选取响应首尾两条，保留解析所需字段及用于区分的首帖和活动时间。
    const cursor =
        'eyJiIjoiMjAyNi0xMS0wOFQyMTozOTo1My43NzA2MTUrMDg6MDAiLCJpIjoxMTcwNDN9';
    final sample = {
      'next_cursor': cursor,
      'topics': [
        {
          'id': 122392,
          'title': '投票测试（单选）',
          'excerpt': '单选，不允许改票 12',
          'node_slug': 'debug',
          'node_name': '测试用节点',
          'author': 'buzhidao10068',
          'author_id': 58513,
          'first_post_id': 1108798,
          'tags': [],
          'created_at': '2026-12-15T19:30:38.646929+08:00',
          'last_posted_at': '2026-12-15T19:30:38.646929+08:00',
          'special': {'kind': 'poll', 'status': 'open', 'at': null},
        },
        {
          'id': 117043,
          'title': '写文章力竭ing',
          'excerpt': null,
          'node_slug': 'chit-chat',
          'node_name': '杂谈',
          'author': 'buzhidao10068',
          'author_id': 58513,
          'first_post_id': 1055375,
          'tags': [],
          'created_at': '2026-11-08T21:26:42.151329+08:00',
          'last_posted_at': '2026-11-08T21:39:53.770615+08:00',
          'last_read_post_number': null,
          'special': null,
        },
      ],
    };
    final requests = <RequestOptions>[];
    final transport = NodeLocApiTransport(
      apiBaseUrl: 'https://www.nodeloc.com/api/v1',
      acceptLanguage: 'zh',
      adapter: _Adapter((options) async {
        requests.add(options);
        return _json(
          requests.length == 1 ? sample : {'topics': [], 'next_cursor': null},
        );
      }),
    );
    addTearDown(transport.close);
    final controller = NodeLocUserRecordsController(
      NodeLocUsersService(transport),
      'buzhidao10068',
      NodeLocUserRecordKind.topics,
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(controller.error, isNull);
    expect(controller.items.map((item) => item.id), [122392, 117043]);
    expect(controller.items.map((item) => item.topicId), [122392, 117043]);
    expect(controller.items.every((item) => item.isTopic), isTrue);
    expect(controller.items.map((item) => item.postNumber), [1, 1]);
    expect(controller.items.first.title, '投票测试（单选）');
    expect(controller.items.first.excerpt, '单选，不允许改票 12');
    expect(controller.items.first.nodeName, '测试用节点');
    expect(controller.items.last.excerpt, isNull);
    expect(
      controller.items.last.createdAt!.toUtc(),
      DateTime.utc(2026, 11, 8, 13, 26, 42, 151, 329),
    );
    expect(controller.hasMore, isTrue);
    await controller.loadMore();
    expect(requests.last.uri.path, '/api/v1/users/buzhidao10068/topics');
    expect(requests.last.queryParameters, {'cursor': cursor, 'limit': 20});
    expect(controller.error, isNull);
    expect(controller.items, hasLength(2));
    expect(controller.hasMore, isFalse);
  });

  test('真实活动和评论保留帖子身份、主题及楼层，空主题和投票是普通空态', () {
    final posts = NodeLocUserRecordsPage.fromJson({
      'posts': _posts,
      'next_cursor': null,
    }, NodeLocUserRecordKind.posts) as NodeLocUserCursorPage;
    final activity = NodeLocUserRecordsPage.fromJson({
      'items': [
        for (final post in _posts) {...post, 'is_topic': false},
      ],
      'next_offset': null,
      'total': 3,
    }, NodeLocUserRecordKind.activity) as NodeLocUserOffsetPage;
    expect(posts.items.map((item) => item.id), [1108605, 1103322, 1103320]);
    expect(posts.items.map((item) => item.topicId), [122367, 120850, 120850]);
    expect(posts.items.map((item) => item.postNumber), [2, 4, 3]);
    expect(posts.items.every((item) => !item.isTopic), isTrue);
    expect(
      activity.items.map((item) => item.id),
      posts.items.map((item) => item.id),
    );
    expect(activity.total, 3);
    expect(
      posts.items.first.createdAt!.toUtc(),
      DateTime.utc(2026, 12, 15, 8, 15, 6, 176, 530),
    );
    for (final (kind, json) in [
      (NodeLocUserRecordKind.topics, {'topics': [], 'next_cursor': null}),
      (
        NodeLocUserRecordKind.voted,
        {'items': [], 'next_offset': null, 'private': false},
      ),
    ]) {
      final page = NodeLocUserRecordsPage.fromJson(json, kind);
      expect(page.items, isEmpty);
      expect(page.isPrivate, isFalse);
    }
  });

  test('畸形身份和类型拒绝解析，可选文字安全降级，空白游标结束', () {
    for (final patch in [
      {'topic_id': 0},
      {'post_number': null},
      {'is_topic': 'false'},
    ]) {
      expect(
        () => NodeLocUserRecordsPage.fromJson({
          'items': [
            {..._posts.first, 'is_topic': false, ...patch},
          ],
        }, NodeLocUserRecordKind.activity),
        throwsFormatException,
      );
    }
    final page = NodeLocUserRecordsPage.fromJson({
      'posts': [
        {..._posts.first, 'excerpt': 1, 'created_at': [], 'node_name': false},
      ],
      'next_cursor': '  ',
    }, NodeLocUserRecordKind.posts) as NodeLocUserCursorPage;
    expect(page.nextCursor, isNull);
    expect(page.items.first.excerpt, isNull);
    expect(page.items.first.createdAt, isNull);
  });

  test('每个端点仅使用自己的分页参数，用户名和游标原样编码', () async {
    final requests = <RequestOptions>[];
    final transport = NodeLocApiTransport(
      apiBaseUrl: 'https://www.nodeloc.com/api/v1',
      acceptLanguage: 'zh',
      adapter: _Adapter((options) async {
        requests.add(options);
        return _json({
          'items': [],
          'posts': [],
          'topics': [],
          'next_offset': null,
          'next_cursor': null,
        });
      }),
    );
    addTearDown(transport.close);
    final service = NodeLocUsersService(transport);
    for (final kind in NodeLocUserRecordKind.values) {
      await service.records('测试+用户?', kind, offset: 7, cursor: ' x+/= ');
      final request = requests.last;
      expect(request.uri.pathSegments, [
        'api',
        'v1',
        'users',
        '测试+用户?',
        kind.name,
      ]);
      expect(request.queryParameters, switch (kind) {
        NodeLocUserRecordKind.activity ||
        NodeLocUserRecordKind.voted => {'offset': 7},
        _ => {'cursor': ' x+/= ', 'limit': 20},
      });
    }
  });

  test('偏移分页失败在原位置重试，主题与帖子同 id 不合并，倒退偏移停止', () async {
    final requests = <RequestOptions>[];
    final responses = [
      _json({
        'items': [
          {..._posts.first, 'is_topic': false},
        ],
        'next_offset': 3,
      }),
      _json({
        'error': {'code': 'failed', 'message': '失败'},
      }, status: 500),
      _json({
        'items': [
          {..._posts.first, 'is_topic': false},
          {..._posts.first, 'is_topic': true, 'post_number': 1},
        ],
        'next_offset': 2,
      }),
    ];
    final transport = NodeLocApiTransport(
      apiBaseUrl: 'https://www.nodeloc.com/api/v1',
      acceptLanguage: 'zh',
      adapter: _Adapter((options) async {
        requests.add(options);
        return responses.removeAt(0);
      }),
    );
    addTearDown(transport.close);
    final controller = NodeLocUserRecordsController(
      NodeLocUsersService(transport),
      'reader',
      NodeLocUserRecordKind.activity,
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    await controller.loadMore();
    expect(controller.error, isNotNull);
    expect(controller.items, hasLength(1));
    await controller.loadMore();
    expect(controller.error, isNull);
    expect(controller.items, hasLength(2));
    expect(controller.hasMore, isFalse);
    expect(requests.map((request) => request.queryParameters['offset']), [
      null,
      3,
      3,
    ]);
  });

  test('分页收到隐私或拒绝响应时清除已显示内容', () async {
    for (final status in [200, 401, 403]) {
      final responses = [
        _json({'posts': _posts, 'next_cursor': ' opaque+/= '}),
        if (status == 200)
          _json({'private': true})
        else
          _json({
            'error': {'code': 'denied', 'message': '拒绝'},
          }, status: status),
      ];
      final requests = <RequestOptions>[];
      final transport = NodeLocApiTransport(
        apiBaseUrl: 'https://www.nodeloc.com/api/v1',
        acceptLanguage: 'zh',
        adapter: _Adapter((options) async {
          requests.add(options);
          return responses.removeAt(0);
        }),
      );
      addTearDown(transport.close);
      final controller = NodeLocUserRecordsController(
        NodeLocUsersService(transport),
        'reader',
        NodeLocUserRecordKind.posts,
      );
      addTearDown(controller.dispose);
      await controller.refresh();
      expect(controller.items, hasLength(3));
      expect(controller.hasMore, isTrue);
      await controller.loadMore();
      expect(requests.last.queryParameters['cursor'], ' opaque+/= ');
      expect(controller.items, isEmpty);
      expect(controller.hasMore, isFalse);
      expect(controller.isPrivate, status == 200);
      expect(controller.error == null, status == 200);
      expect(controller.hasPage, status == 200);
    }
  });

  test('429 遵循 Retry-After 并阻止刷新和分页重试', () async {
    final requests = <RequestOptions>[];
    final responses = [
      ResponseBody.fromString(
        '{}',
        429,
        headers: {
          'retry-after': ['1'],
        },
      ),
      _json({'posts': _posts, 'next_cursor': 'next'}),
    ];
    final transport = NodeLocApiTransport(
      apiBaseUrl: 'https://www.nodeloc.com/api/v1',
      acceptLanguage: 'zh',
      adapter: _Adapter((options) async {
        requests.add(options);
        return responses.removeAt(0);
      }),
    );
    addTearDown(transport.close);
    final controller = NodeLocUserRecordsController(
      NodeLocUsersService(transport),
      'reader',
      NodeLocUserRecordKind.posts,
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(controller.retryAfterSeconds, 1);
    await controller.refresh();
    await controller.loadMore();
    expect(requests, hasLength(1));
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(controller.retryAfterSeconds, 0);
    await controller.refresh();
    expect(requests, hasLength(2));
    expect(controller.items, hasLength(3));
  });

  test('换号同步清空并拒收旧请求，销毁后不再请求', () async {
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 1, bearerToken: 'account-a');
    addTearDown(session.dispose);
    final pending = Completer<ResponseBody>();
    final started = Completer<void>();
    var requests = 0;
    final transport = NodeLocApiTransport(
      acceptLanguage: 'zh',
      session: session,
      adapter: _Adapter((_) async {
        requests++;
        if (requests == 2) {
          started.complete();
          return pending.future;
        }
        return _json({
          'posts': requests == 1 ? _posts : [],
          'next_cursor': requests == 1 ? 'next' : null,
        });
      }),
    );
    addTearDown(transport.close);
    final controller = NodeLocUserRecordsController(
      NodeLocUsersService(transport),
      'reader',
      NodeLocUserRecordKind.posts,
    );
    await controller.refresh();
    expect(controller.items, hasLength(3));
    expect(controller.hasMore, isTrue);
    final old = controller.loadMore();
    await started.future;
    final loaded = Completer<void>();
    controller.addListener(() {
      if (!controller.busy && !loaded.isCompleted) loaded.complete();
    });
    session.setAccount(userId: 2, bearerToken: 'account-b');
    expect(controller.items, isEmpty);
    await loaded.future;
    pending.complete(_json({'posts': _posts, 'next_cursor': null}));
    await old;
    expect(controller.items, isEmpty);
    controller.dispose();
    session.setAnonymous();
    expect(requests, 3);
  });
}
