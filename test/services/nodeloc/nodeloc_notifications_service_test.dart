import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_notification.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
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
  test('三种已读请求严格发送对象并要求 204，重复标记安全', () async {
    final h = _Harness((_) async => ResponseBody.fromString('', 204));
    await h.service.markRead(id: 240);
    await h.service.markRead(id: 240);
    await h.service.markRead(upToId: 240);
    await h.service.markRead();
    expect(h.adapter.requests.map((r) => jsonDecode(r.data as String)), [
      {'id': 240},
      {'id': 240},
      {'up_to_id': 240},
      {},
    ]);
    for (final request in h.adapter.requests) {
      expect(request.method, 'POST');
      expect(request.uri.path, '/api/v1/notifications/read');
      expect(request.headers['authorization'], 'Bearer account-a');
      expect(
        request.headers.keys.map((k) => k.toLowerCase()),
        isNot(contains('cookie')),
      );
    }
    await expectLater(
      h.service.markRead(id: 1, upToId: 2),
      throwsArgumentError,
    );
    await expectLater(h.service.markRead(id: 0), throwsArgumentError);
    final invalid = _Harness((_) async => _json({}));
    await expectLater(
      invalid.service.markRead(),
      throwsA(isA<NodeLocProtocolException>()),
    );
  });

  test('写失败保留通知，显式重试后刷新未读筛选与账号总数', () async {
    var writes = 0;
    final h = _Harness((r) async {
      if (r.method == 'POST') {
        return ++writes == 1
            ? _json({}, 503)
            : ResponseBody.fromString('', 204);
      }
      return _json(_page(writes < 2 ? [240] : [], unread: writes < 2 ? 1 : 0));
    });
    await h.controller.setFilter(NodeLocNotificationFilter.unread);
    await h.controller.markRead(id: 240);
    expect(h.controller.notifications.single.id, 240);
    expect(h.controller.unread, 1);
    expect(h.controller.readError, isA<NodeLocApiException>());
    await h.controller.retryMarkRead();
    expect(writes, 2);
    expect(h.controller.readError, isNull);
    expect(h.controller.notifications, isEmpty);
    expect(h.controller.unread, 0);
    expect(h.adapter.requests.last.queryParameters['filter'], 'unread');
  });

  for (final seconds in [2, null]) {
    testWidgets('已读限流 $seconds 秒期间拦截所有写入，到期仅允许手动重试', (tester) async {
      Future<void> settleRequest(Future<void> request) async {
        var completed = false;
        final pending = request.whenComplete(() => completed = true);
        for (var attempt = 0; attempt < 100 && !completed; attempt++) {
          await tester.pump(const Duration(milliseconds: 1));
        }
        expect(completed, isTrue, reason: '模拟请求应在限流计时结束前完成');
        await pending;
      }

      var writes = 0;
      final h = _Harness((r) async {
        if (r.method != 'POST') return _json(_page([240]));
        return ++writes == 1
            ? ResponseBody.fromString(
                '{}',
                429,
                headers: {
                  if (seconds != null) 'retry-after': ['$seconds'],
                },
              )
            : ResponseBody.fromString('', 204);
      });
      await settleRequest(h.controller.markRead(id: 240));
      expect(h.controller.isReadRateLimited, isTrue);
      await h.controller.retryMarkRead();
      await h.controller.markRead(id: 241);
      await h.controller.markRead(upToId: 241);
      await h.controller.markRead();
      await tester.pump(Duration(seconds: (seconds ?? 60) - 1));
      await h.controller.retryMarkRead();
      expect(writes, 1);
      await tester.pump(const Duration(seconds: 1));
      expect(h.controller.canMarkRead, isTrue);
      expect(writes, 1);
      await settleRequest(h.controller.retryMarkRead());
      expect(writes, 2);
      expect(h.controller.readError, isNull);
      expect(
        jsonDecode(
          h.adapter.requests.where((r) => r.method == 'POST').last.data
              as String,
        ),
        {'id': 240},
      );
    });
  }

  test('账号切换隔离限流并清除旧重试参数，切回原账号仍遵守等待', () async {
    var writes = 0;
    final h = _Harness((r) async {
      if (r.method != 'POST') return _json(_page([]));
      return ++writes == 1
          ? ResponseBody.fromString(
              '{}',
              429,
              headers: {
                'retry-after': ['120'],
              },
            )
          : ResponseBody.fromString('', 204);
    });
    await h.controller.markRead(id: 240);
    expect(h.controller.isReadRateLimited, isTrue);
    h.session.setAccount(userId: 2, bearerToken: 'account-b');
    expect(h.controller.isReadRateLimited, isFalse);
    expect(h.controller.readError, isNull);
    await h.controller.retryMarkRead();
    expect(writes, 1);
    await h.controller.markRead(id: 241);
    expect(writes, 2);
    expect(
      h.adapter.requests
          .where((r) => r.method == 'POST')
          .last
          .headers['authorization'],
      'Bearer account-b',
    );
    h.session.setAccount(userId: 1, bearerToken: 'account-a-new');
    expect(h.controller.isReadRateLimited, isTrue);
    await h.controller.markRead();
    expect(writes, 2);
  });

  testWidgets('控制器销毁和语言重建保留限流，其他站点不受影响，到期不自动提交', (tester) async {
    final h = _Harness(
      (r) async => r.method == 'POST'
          ? ResponseBody.fromString(
              '{}',
              429,
              headers: {
                'retry-after': ['5'],
              },
            )
          : _json(_page([])),
    );
    // 用临时页面控制器触发限流，再销毁它；共享会话继续持有等待。
    final original = NodeLocNotificationsController(h.service);
    final pending = original.markRead(id: 240);
    for (var i = 0; i < 100 && !original.isReadRateLimited; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    expect(original.isReadRateLimited, isTrue);
    await pending;
    original.dispose();
    final transport = NodeLocApiTransport(
      session: h.session,
      acceptLanguage: 'en',
      adapter: h.adapter,
    );
    final reopened = NodeLocNotificationsController(
      NodeLocNotificationsService(transport),
    );
    addTearDown(() {
      reopened.dispose();
      transport.close();
    });
    final otherSite = NodeLocSession(
      NodeLocSiteConfig(siteOrigin: 'https://other.example'),
    )..setAccount(userId: 1, bearerToken: 'other');
    addTearDown(otherSite.dispose);
    expect(otherSite.notificationReadCooldown.isLimited(1), isFalse);
    expect(reopened.canMarkRead, isFalse);
    await reopened.markRead();
    await tester.pump(const Duration(seconds: 4));
    expect(reopened.canMarkRead, isFalse);
    var notifications = 0;
    reopened.addListener(() => notifications++);
    await tester.pump(const Duration(seconds: 1));
    expect(reopened.canMarkRead, isTrue);
    expect(notifications, 1);
    expect(h.adapter.requests.where((r) => r.method == 'POST'), hasLength(1));
  });

  test('写成功刷新失败只重试查询，不重复提交成功操作', () async {
    var reads = 0;
    final h = _Harness(
      (r) async => r.method == 'POST'
          ? ResponseBody.fromString('', 204)
          : ++reads == 2
          ? _json({}, 503)
          : _json(_page([1])),
    );
    await h.controller.refresh();
    await h.controller.markRead();
    expect(h.controller.initialFailed, isTrue);
    expect(h.controller.readError, isNull);
    await h.controller.retryMarkRead();
    await h.controller.refresh();
    expect(h.adapter.requests.where((r) => r.method == 'POST'), hasLength(1));
  });

  test('写操作单飞且旧分页不能覆盖成功写入后的列表', () async {
    final oldPage = Completer<ResponseBody>();
    final write = Completer<ResponseBody>();
    var read = false;
    final h = _Harness((r) async {
      if (r.method == 'POST') return write.future;
      if (r.queryParameters['before'] != null) return oldPage.future;
      return _json(
        _page(read ? [] : [4], next: read ? null : 3, unread: read ? 0 : 1),
      );
    });
    await h.controller.refresh();
    final loading = h.controller.loadMore();
    await _waitUntil(() => h.adapter.requests.length == 2);
    final writing = h.controller.markRead(upToId: 4);
    await h.controller.markRead();
    await h.controller.setFilter(NodeLocNotificationFilter.unread);
    expect(h.controller.filter, NodeLocNotificationFilter.all);
    await _waitUntil(() => h.adapter.requests.length == 3);
    read = true;
    write.complete(ResponseBody.fromString('', 204));
    await writing;
    oldPage.complete(_json(_page([3], unread: 99)));
    await loading;
    expect(h.controller.notifications, isEmpty);
    expect(h.controller.unread, 0);
    expect(h.adapter.requests.where((r) => r.method == 'POST'), hasLength(1));
  });

  test('账号切换后旧写结果不能触发新账号刷新，匿名禁写和订阅', () async {
    final pending = Completer<ResponseBody>();
    final h = _Harness(
      (r) async =>
          r.method == 'POST' ? pending.future : _json(_page([2], unread: 2)),
    );
    final writing = h.controller.markRead(id: 1);
    await _waitUntil(() => h.adapter.requests.length == 1);
    h.session.setAccount(userId: 2, bearerToken: 'account-b');
    await _waitUntil(() => !h.controller.isLoading);
    pending.complete(ResponseBody.fromString('', 204));
    await writing;
    expect(h.controller.notifications.single.id, 2);
    expect(h.adapter.requests, hasLength(2));
    h.session.setAnonymous();
    await expectLater(
      h.service.markRead(),
      throwsA(isA<NodeLocNotificationLoginRequired>()),
    );
    await expectLater(
      h.service.unreadStream(cancelToken: CancelToken()).toList(),
      throwsA(isA<NodeLocNotificationLoginRequired>()),
    );
    expect(h.adapter.requests, hasLength(2));
  });

  test('SSE 跨字节分块、多行 JSON、心跳及未知事件，断线半帧丢弃', () async {
    final bytes = utf8.encode(
      '\ufeff: 心跳\r\nevent: unread\r\ndata: {\r\ndata: "unread":3}\r\n\r\n'
      'event: other\ndata: broken\n\nevent: unread\ndata: {"unread":0}\n\n'
      'event: unread\ndata: {"unread":99}',
    );
    final h = _Harness(
      (_) async => ResponseBody(
        Stream.fromIterable(bytes.map((byte) => Uint8List.fromList([byte]))),
        200,
        headers: {
          'content-type': ['text/event-stream; charset=utf-8'],
        },
      ),
    );
    expect(await h.service.unreadStream(cancelToken: CancelToken()).toList(), [
      3,
      0,
    ]);
    final request = h.adapter.requests.single;
    expect(request.headers['accept'], 'text/event-stream');
    expect(request.headers['authorization'], 'Bearer account-a');
    expect(request.followRedirects, isFalse);
    expect(request.uri.path, '/api/v1/notifications/stream');
  });

  test('SSE 非法计数、错误内容类型及重定向不当作正常事件', () async {
    for (final payload in ['{"unread":-1}', '{"unread":"1"}', '{}', 'broken']) {
      final h = _Harness(
        (_) async => ResponseBody.fromString(
          'event: unread\ndata: $payload\n\n',
          200,
          headers: {
            'content-type': ['text/event-stream'],
          },
        ),
      );
      await expectLater(
        h.service.unreadStream(cancelToken: CancelToken()).toList(),
        throwsFormatException,
      );
    }
    final invalid = _Harness((_) async => _json({}));
    await expectLater(
      invalid.service.unreadStream(cancelToken: CancelToken()).toList(),
      throwsA(isA<NodeLocProtocolException>()),
    );
    final redirect = _Harness(
      (_) async => ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': ['https://elsewhere.test/stream'],
        },
      ),
    );
    await expectLater(
      redirect.service.unreadStream(cancelToken: CancelToken()).toList(),
      throwsA(isA<NodeLocApiException>()),
    );
    expect(redirect.adapter.requests, hasLength(1));
  });

  test('SSE 新总数不被迟到列表覆盖，退出关闭流且禁止重连', () async {
    final stream = StreamController<Uint8List>();
    var cancelled = false;
    stream.onCancel = () => cancelled = true;
    final oldList = Completer<ResponseBody>();
    var reads = 0;
    final h = _Harness((r) async {
      if (r.uri.path.endsWith('/stream')) {
        return ResponseBody(
          stream.stream,
          200,
          headers: {
            'content-type': ['text/event-stream'],
          },
        );
      }
      return ++reads == 1 ? oldList.future : _json(_page([2], unread: 4));
    });
    final loading = h.controller.refresh();
    h.controller.setRealtime(true);
    await _waitUntil(() => h.adapter.requests.length == 2);
    stream.add(
      Uint8List.fromList(utf8.encode('event: unread\ndata: {"unread":4}\n\n')),
    );
    await _waitUntil(() => h.controller.unread == 4);
    oldList.complete(_json(_page([1], unread: 99)));
    await loading;
    expect(h.controller.unread, 4);
    await _waitUntil(() => reads == 2 && !h.controller.isLoading);
    h.session.setAnonymous();
    await _waitUntil(() => cancelled);
    expect(h.controller.unread, isNull);
    expect(h.controller.notifications, isEmpty);
    await stream.close();
  });

  test('SSE 断线退避一秒后重连，首次快照刷新列表，暂停停止连接', () async {
    final streams = <StreamController<Uint8List>>[];
    var reads = 0;
    final h = _Harness((r) async {
      if (r.uri.path.endsWith('/stream')) {
        final stream = StreamController<Uint8List>();
        streams.add(stream);
        return ResponseBody(
          stream.stream,
          200,
          headers: {
            'content-type': ['text/event-stream'],
          },
        );
      }
      reads++;
      return _json(_page([reads], unread: 3));
    });
    await h.controller.refresh();
    h.controller.setRealtime(true);
    await _waitUntil(() => streams.length == 1);
    streams.first.add(
      Uint8List.fromList(utf8.encode('event: unread\ndata: {"unread":3}\n\n')),
    );
    await _waitUntil(() => reads == 2 && !h.controller.isLoading);
    await streams.first.close();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(streams, hasLength(1));
    await _waitUntil(() => streams.length == 2);
    streams.last.add(
      Uint8List.fromList(utf8.encode('event: unread\ndata: {"unread":3}\n\n')),
    );
    await _waitUntil(() => reads == 3 && !h.controller.isLoading);
    h.controller.setRealtime(false);
    await streams.last.close();
    expect(h.controller.notifications.single.id, 3);
  });

  test('SSE 401 清空会话内容并停止后续列表及流请求', () async {
    final h = _Harness(
      (r) async =>
          r.uri.path.endsWith('/stream') ? _json({}, 401) : _json(_page([1])),
    );
    await h.controller.refresh();
    h.controller.setRealtime(true);
    await _waitUntil(() => h.controller.requiresLogin);
    expect(h.controller.notifications, isEmpty);
    await h.controller.refresh();
    expect(h.adapter.requests, hasLength(2));
  });

  test('SSE 握手未完成时暂停，迟到响应不能更新计数或重连', () async {
    final pending = Completer<ResponseBody>();
    final h = _Harness((_) => pending.future);
    h.controller.setRealtime(true);
    await _waitUntil(() => h.adapter.requests.length == 1);
    h.controller.setRealtime(false);
    pending.complete(
      ResponseBody.fromString(
        'event: unread\ndata: {"unread":99}\n\n',
        200,
        headers: {
          'content-type': ['text/event-stream'],
        },
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(h.controller.unread, isNull);
    expect(h.adapter.requests, hasLength(1));
  });

  test('已读 401 清空私有内容，不能重试失效身份的写入', () async {
    final h = _Harness(
      (r) async => r.method == 'POST' ? _json({}, 401) : _json(_page([1])),
    );
    await h.controller.refresh();
    await h.controller.markRead(id: 1);
    expect(h.controller.requiresLogin, isTrue);
    expect(h.controller.notifications, isEmpty);
    expect(h.controller.unread, isNull);
    await h.controller.retryMarkRead();
    await h.controller.markRead();
    expect(h.adapter.requests, hasLength(2));
  });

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
