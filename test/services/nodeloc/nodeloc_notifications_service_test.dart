import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_notification.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_notifications_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_notifications_service.dart';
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

ResponseBody _json(Object? body, [int status = 200]) =>
    ResponseBody.fromString(jsonEncode(body), status);

// 分页异常与账号隔离用合成响应；真实首屏、下一页及空尾页样本位于 fixtures。
Map<String, Object?> _page(List<int> ids, {Object? next, int unread = 7}) => {
  'notifications': [
    for (final id in ids) {'id': id, 'kind': 'reply', 'read': false},
  ],
  'unread': unread,
  'next_before': next,
};

final class _Harness {
  _Harness(Future<ResponseBody> Function(RequestOptions) respond) {
    session.setAccount(userId: 1, bearerToken: 'account-a');
    adapter = _Adapter(respond);
    transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh-CN',
      adapter: adapter,
    );
    service = NodeLocNotificationsService(transport);
    controller = NodeLocNotificationsController(service);
    addTearDown(() {
      controller.dispose();
      transport.close(force: true);
      session.dispose();
    });
  }

  final session = NodeLocSession(NodeLocSiteConfig.production);
  late final _Adapter adapter;
  late final NodeLocApiTransport transport;
  late final NodeLocNotificationsService service;
  late final NodeLocNotificationsController controller;
}

// Dio 的拦截器跨越多个事件循环，等待可观察状态而非固定一次微任务。
Future<void> _waitUntil(bool Function() ready) async {
  final deadline = Stopwatch()..start();
  while (!ready()) {
    if (deadline.elapsed > const Duration(seconds: 2)) {
      fail('等待请求或控制器状态超时');
    }
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

void main() {
  final fixtures = jsonDecode(
    File('test/fixtures/nodeloc_notifications.json').readAsStringSync(),
  ) as Map<String, dynamic>;

  test('用户提供的三份真实响应解码字段、时区、聚合人数和空末页', () {
    final all = NodeLocNotificationsPageData.fromJson(fixtures['all']);
    expect(all.nextBefore, 440412);
    expect(all.unread, 0);
    final vote = all.notifications.first;
    expect(vote.id, 441169);
    expect(vote.kind, 'vote');
    expect(vote.actor, 'Kingjames');
    expect(vote.actorCount, 3);
    expect(vote.actorAvatar, startsWith('https://static.nodeloc.com/'));
    expect(vote.followingActor, isFalse);
    expect(vote.topicId, 120887);
    expect(vote.postNumber, 5);
    expect(vote.postId, 1094184);
    expect(vote.read, isTrue);
    expect(
      vote.createdAt!.toUtc(),
      DateTime.utc(2026, 12, 5, 23, 37, 26, 535, 147),
    );
    expect(all.notifications.last.actorAvatar, isNull);
    expect(all.notifications.last.excerpt, contains('@buzhidao10068'));
    final reply = NodeLocNotificationsPageData.fromJson(fixtures['reply']);
    expect(reply.notifications.first.data['pref'], 'reply_comment');
    expect(reply.notifications.first.postNumber, 26);
    expect(reply.nextBefore, 439921);
    final unread = NodeLocNotificationsPageData.fromJson(fixtures['unread']);
    expect(unread.notifications, isEmpty);
    expect(unread.nextBefore, isNull);
  });

  test('未知类型及缺失可选字段不丢通知，非法信封或 id 报错', () {
    final item = NodeLocNotification.fromJson({'id': 1, 'kind': 'future_kind'});
    expect(item.kind, 'future_kind');
    expect(item.actor, isNull);
    expect(item.read, isNull);
    expect(item.createdAt, isNull);
    expect(item.excerpt, isNull);
    expect(NodeLocNotification.fromJson({'id': 2}).kind, isEmpty);
    for (final json in [
      null,
      {},
      {'notifications': [], 'unread': -1},
      {'notifications': [], 'unread': '0'},
      {
        'notifications': [null],
        'unread': 0,
      },
      {
        'notifications': [
          {'id': 0},
        ],
        'unread': 0,
      },
    ]) {
      expect(
        () => NodeLocNotificationsPageData.fromJson(json),
        throwsFormatException,
      );
    }
  });

  test('真实默认及回复列表追加第二页，切换筛选重置游标和内容', () async {
    final h = _Harness((request) async {
      final query = request.queryParameters;
      final filter = query['filter'] ?? 'all';
      final before = query['before'];
      if (before != null) {
        expect(before, filter == 'all' ? 440412 : 439921);
      }
      return _json(fixtures['$filter${before == null ? '' : '_next'}']);
    });

    await h.controller.refresh();
    await h.controller.loadMore();
    expect(h.adapter.requests[0].queryParameters, {'limit': 30});
    expect(h.adapter.requests[1].queryParameters, {
      'before': 440412,
      'limit': 30,
    });
    expect(h.controller.notifications.map((e) => e.id), [
      441169,
      440412,
      440176,
      439921,
    ]);
    expect(h.controller.unread, 0);
    expect(h.controller.hasMore, isTrue);
    expect(h.controller.loadMoreFailed, isFalse);

    await h.controller.setFilter(NodeLocNotificationFilter.reply);
    expect(h.controller.notifications.map((e) => e.id), [440176, 439921]);
    expect(h.adapter.requests[2].queryParameters, {
      'filter': 'reply',
      'limit': 30,
    });
    await h.controller.loadMore();
    expect(h.adapter.requests[3].queryParameters, {
      'filter': 'reply',
      'before': 439921,
      'limit': 30,
    });
    expect(h.controller.notifications.map((e) => e.id), [
      440176,
      439921,
      439607,
      437260,
    ]);
    final replies = h.controller.notifications;
    expect(replies[2].actorAvatar, endsWith('.gif'));
    expect(replies[2].postNumber, 9);
    expect(replies.last.postNumber, 2);
    expect(replies.last.data['reply_to'], 'topic');
    expect(replies.last.data.containsKey('pref'), isFalse);
    expect(replies.last.excerpt, '什么都看不到啊');
    expect(h.controller.unread, 0);
    expect(h.controller.hasMore, isTrue);
    expect(h.controller.loadMoreFailed, isFalse);
    expect(
      NodeLocNotificationsPageData.fromJson(fixtures['reply_next']).nextBefore,
      437260,
    );
  });

  test('默认及回复的真实空尾页保留已有内容并停止后续请求', () async {
    for (final filter in [
      NodeLocNotificationFilter.all,
      NodeLocNotificationFilter.reply,
    ]) {
      final tail = fixtures['${filter.name}_tail'];
      final h = _Harness((request) async {
        if (request.queryParameters['before'] == 1) return _json(tail);
        // 前置页仅用于将控制器推进到 before=1，不代表真实历史分页链。
        return _json(_page([2], next: 1));
      });
      final page = await h.service.list(filter: filter, before: 1, limit: 2);
      expect(h.adapter.requests.single.queryParameters, {
        if (filter != NodeLocNotificationFilter.all) 'filter': filter.name,
        'before': 1,
        'limit': 2,
      });
      expect(page.notifications, isEmpty);
      expect(page.nextBefore, isNull);
      expect(page.unread, 0);

      if (filter == NodeLocNotificationFilter.all) {
        await h.controller.refresh();
      } else {
        await h.controller.setFilter(filter);
      }
      expect(h.controller.hasMore, isTrue);
      await h.controller.loadMore();
      expect(h.adapter.requests.last.queryParameters, {
        if (filter != NodeLocNotificationFilter.all) 'filter': filter.name,
        'before': 1,
        'limit': 30,
      });
      expect(h.controller.notifications.single.id, 2);
      expect(h.controller.unread, 0);
      expect(h.controller.hasMore, isFalse);
      expect(h.controller.loadMoreFailed, isFalse);
      await h.controller.loadMore();
      await h.controller.loadMore();
      expect(h.adapter.requests, hasLength(3));
    }
  });

  test('默认、省略过滤参数、全部筛选值及整数/字符串游标按原样传回', () async {
    final h = _Harness((_) async => _json(fixtures['unread']));
    await h.service.list(limit: 2);
    expect(h.adapter.requests.first.queryParameters, {'limit': 2});
    for (final filter in NodeLocNotificationFilter.values.skip(1)) {
      await h.service.list(filter: filter, before: 440412);
      expect(h.adapter.requests.last.queryParameters, {
        'filter': filter.name,
        'before': 440412,
        'limit': 30,
      });
    }
    await h.service.list(before: '000440412+/=');
    expect(
      h.adapter.requests.last.uri.queryParameters['before'],
      '000440412+/=',
    );
    expect(
      h.adapter.requests.every(
        (r) => r.method == 'GET' && r.uri.path == '/api/v1/notifications',
      ),
      isTrue,
    );
    expect(
      h.adapter.requests.first.headers['authorization'],
      'Bearer account-a',
    );
    expect(h.adapter.requests.first.headers['Accept-Language'], 'zh-CN');
    await expectLater(h.service.list(limit: 51), throwsArgumentError);
    await expectLater(h.service.list(before: {}), throwsArgumentError);
  });

  test('匿名和无会话调用均不发网络请求', () async {
    final h = _Harness((_) async => _json(_page([])));
    h.session.setAnonymous();
    await h.controller.refresh();
    await h.controller.loadMore();
    await expectLater(
      h.service.list(),
      throwsA(isA<NodeLocNotificationLoginRequired>()),
    );
    expect(h.controller.requiresLogin, isTrue);
    expect(h.controller.isLoading, isFalse);
    expect(h.controller.unread, isNull);
    final transport = NodeLocApiTransport(
      apiBaseUrl: 'https://www.nodeloc.com/api/v1',
      acceptLanguage: 'zh',
      adapter: h.adapter,
    );
    addTearDown(transport.close);
    await expectLater(
      NodeLocNotificationsService(transport).list(),
      throwsA(isA<NodeLocNotificationLoginRequired>()),
    );
    expect(h.adapter.requests, isEmpty);
  });

  test('分页原样传游标、保序去重，unread 使用账号总数，末页停止', () async {
    final pages = [
      _page([5, 4], next: '0004'),
      _page([4, 3], next: 3, unread: 9),
      _page([2], unread: 9),
    ];
    final h = _Harness((_) async => _json(pages.removeAt(0)));
    await h.controller.refresh();
    await h.controller.loadMore();
    expect(h.adapter.requests.last.queryParameters['before'], '0004');
    expect(h.controller.notifications.map((e) => e.id), [5, 4, 3]);
    expect(h.controller.unread, 9);
    await h.controller.loadMore();
    expect(h.adapter.requests.last.queryParameters['before'], 3);
    await h.controller.loadMore();
    expect(h.adapter.requests, hasLength(3));
    expect(h.controller.hasMore, isFalse);
    expect(h.controller.notifications.map((e) => e.id), [5, 4, 3, 2]);
  });

  test('重复、循环游标和带游标空页终止分页', () async {
    for (final pages in [
      [
        _page([5], next: 4),
        _page([4], next: 4),
      ],
      [
        _page([5], next: 4),
        _page([4], next: 3),
        _page([3], next: 4),
      ],
      [
        _page([5], next: 4),
        _page([], next: 3),
      ],
      [_page([], next: 4)],
    ]) {
      final responses = List.of(pages);
      final h = _Harness((_) async => _json(responses.removeAt(0)));
      await h.controller.refresh();
      for (var i = 0; i < 5; i++) {
        await h.controller.loadMore();
      }
      expect(h.controller.hasMore, isFalse);
      expect(h.adapter.requests, hasLength(pages.length));
    }
  });

  test('缺失或非法分页字段不会推算游标', () async {
    for (final value in [null, '', ' ', {}, [], 0, -1, 1.5]) {
      final h = _Harness((_) async => _json(_page([1], next: value)));
      await h.controller.refresh();
      await h.controller.loadMore();
      expect(h.adapter.requests, hasLength(1));
    }
    final h = _Harness((_) async => _json(_page([1])..remove('next_before')));
    await h.controller.refresh();
    await h.controller.loadMore();
    expect(h.adapter.requests, hasLength(1));
  });

  test('分页失败保留原列表和游标供重试，刷新从第一页重来', () async {
    final responses = [
      _json(_page([5], next: 4)),
      _json({
        'error': {'message': '稍后重试'},
      }, 503),
      _json(_page([3])),
      _json(_page([8], next: 4)),
    ];
    final h = _Harness((_) async => responses.removeAt(0));
    await h.controller.refresh();
    await h.controller.loadMore();
    expect(h.controller.loadMoreFailed, isTrue);
    expect(h.controller.notifications.single.id, 5);
    expect(h.controller.hasMore, isTrue);
    await h.controller.loadMore();
    expect(h.adapter.requests[1].queryParameters['before'], 4);
    expect(h.adapter.requests[2].queryParameters['before'], 4);
    expect(h.controller.loadMoreFailed, isFalse);
    final identity = h.controller.identity;
    await h.controller.refresh();
    expect(h.controller.identity, isNot(same(identity)));
    expect(h.controller.notifications.single.id, 8);
    expect(
      h.adapter.requests.last.queryParameters.containsKey('before'),
      isFalse,
    );
  });

  test('筛选废弃未完成分页，迟到成功不会进入新列表', () async {
    final old = Completer<ResponseBody>();
    final pages = [
      Future.value(_json(_page([5], next: 4))),
      old.future,
      Future.value(_json(_page([9], unread: 2))),
    ];
    final h = _Harness((_) => pages.removeAt(0));
    await h.controller.refresh();
    final loading = h.controller.loadMore();
    await _waitUntil(() => h.adapter.requests.length == 2);
    await h.controller.setFilter(NodeLocNotificationFilter.mention);
    old.complete(_json(_page([4], next: 3, unread: 99)));
    await loading;
    expect(h.controller.notifications.single.id, 9);
    expect(h.controller.unread, 2);
    expect(h.controller.hasMore, isFalse);
    expect(h.adapter.requests.last.queryParameters, {
      'filter': 'mention',
      'limit': 30,
    });
  });

  test('A 到 B 到匿名同步清空私有内容和计数，迟到错误不污染新账号', () async {
    final old = Completer<ResponseBody>();
    final accountB = Completer<ResponseBody>();
    final pages = [
      Future.value(_json(_page([5], next: 4))),
      old.future,
      accountB.future,
    ];
    final h = _Harness((_) => pages.removeAt(0));
    await h.controller.refresh();
    final loading = h.controller.loadMore();
    await _waitUntil(() => h.adapter.requests.length == 2);
    h.session.setAccount(userId: 2, bearerToken: 'account-b');
    expect(h.controller.notifications, isEmpty);
    expect(h.controller.unread, isNull);
    expect(h.controller.hasMore, isFalse);
    await _waitUntil(() => h.adapter.requests.length == 3);
    old.complete(
      _json({
        'error': {'code': 'unauthorized'},
      }, 401),
    );
    await loading;
    expect(h.controller.requiresLogin, isFalse);
    accountB.complete(_json(_page([20], next: 19, unread: 1)));
    await _waitUntil(() => !h.controller.isLoading);
    expect(h.controller.notifications.single.id, 20);
    expect(
      h.adapter.requests.last.headers['authorization'],
      'Bearer account-b',
    );
    h.session.setAnonymous();
    expect(h.controller.notifications, isEmpty);
    expect(h.controller.unread, isNull);
    expect(h.controller.hasMore, isFalse);
    expect(h.controller.error, isNull);
    expect(h.controller.requiresLogin, isTrue);
    expect(h.adapter.requests, hasLength(3));
  });

  test('并发加载只请求一次，退出页面废弃迟到响应', () async {
    final pending = Completer<ResponseBody>();
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 1, bearerToken: 'test-token');
    final adapter = _Adapter((_) => pending.future);
    final transport = NodeLocApiTransport(
      session: session,
      acceptLanguage: 'zh',
      adapter: adapter,
    );
    addTearDown(transport.close);
    addTearDown(session.dispose);
    final controller = NodeLocNotificationsController(
      NodeLocNotificationsService(transport),
    );
    var notifications = 0;
    controller.addListener(() => notifications++);
    final loading = controller.refresh();
    await controller.loadMore();
    await _waitUntil(() => adapter.requests.length == 1);
    expect(adapter.requests, hasLength(1));
    controller.dispose();
    final before = notifications;
    pending.complete(_json(_page([5])));
    await loading;
    expect(notifications, before);
  });

  test('分页 401 清空私有数据且停止请求，会话更新后恢复', () async {
    final responses = [
      _json(_page([5], next: 4)),
      _json({}, 401),
      _json(_page([9])),
    ];
    final h = _Harness((_) async => responses.removeAt(0));
    await h.controller.refresh();
    await h.controller.loadMore();
    expect(h.controller.requiresLogin, isTrue);
    expect(h.controller.notifications, isEmpty);
    expect(h.controller.unread, isNull);
    await h.controller.refresh();
    await h.controller.loadMore();
    expect(h.adapter.requests, hasLength(2));
    h.session.setAccount(userId: 1, bearerToken: 'renewed-token');
    await _waitUntil(() => !h.controller.isLoading);
    expect(h.controller.requiresLogin, isFalse);
    expect(h.controller.notifications.single.id, 9);
  });
}
