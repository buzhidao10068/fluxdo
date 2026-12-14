import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_bookmark.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_bookmarks_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_bookmarks_service.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_topic_detail_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_topic_detail_service.dart';

import 'nodeloc_auth_test.dart' show AuthAdapter, authReply;

ResponseBody _page(List<int> ids, [int? next]) => authReply({
  'bookmarks': [
    for (final id in ids)
      {
        'id': id,
        'post_id': 900 + id,
        'topic_id': 42,
        'topic_title': '测试主题',
        'author': 'test',
        'post_number': id + 1,
        'html': '<p>内容</p>',
        'created_at': '2026-01-01T12:00:00+08:00',
      },
  ],
  'next_before': next,
});

ResponseBody _topic(int id, bool? saved, {int? next}) => authReply({
  'topic': {'id': 42},
  'posts': [
    {
      'id': id,
      'post_number': id - 900,
      'html': '<p>正文</p>',
      'viewer_bookmarked': ?saved,
    },
  ],
  'permissions': {'reply': false},
  'next_after': next,
});

void main() {
  late NodeLocSession session;
  late AuthAdapter adapter;
  late NodeLocBookmarksService service;
  late NodeLocApiTransport transport;

  setUp(() {
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 1, bearerToken: 'test-one');
    adapter = AuthAdapter((_) => _page([9], 70));
    transport = NodeLocApiTransport(
      acceptLanguage: 'zh',
      session: session,
      adapter: adapter,
    );
    service = NodeLocBookmarksService(transport);
    addTearDown(session.dispose);
    addTearDown(transport.close);
  });

  NodeLocBookmarksController list() {
    final controller = NodeLocBookmarksController(service);
    addTearDown(controller.dispose);
    return controller;
  }

  Future<NodeLocTopicDetailController> topic([bool? saved = false]) async {
    adapter.respond = (_) => _topic(901, saved, next: 60);
    final controller = NodeLocTopicDetailController(
      NodeLocTopicDetailService(transport),
      42,
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    return controller;
  }

  test('首屏字段与分页游标独立，格式错误不当成空列表', () async {
    final page = await service.list(scope: session.scope, limit: 1);
    final request = adapter.requests.single;
    expect(request.method, 'GET');
    expect(request.uri.path, '/api/v1/bookmarks');
    expect(request.uri.queryParameters, {'limit': '1'});
    final item = page.bookmarks.single;
    expect(
      [item.id, item.postId, item.topicId, item.postNumber],
      [9, 909, 42, 10],
    );
    expect(page.nextBefore, 70);
    for (final invalid in [
      {},
      {
        'bookmarks': [{}],
      },
      {'bookmarks': [], 'next_before': 'bad'},
    ]) {
      expect(
        () => NodeLocBookmarkPage.fromJson(invalid),
        throwsFormatException,
      );
    }
  });

  test('退出和旧会话均不能发出读写请求', () async {
    final prior = session.scope;
    session.setAnonymous();
    for (final scope in [prior, session.scope]) {
      final stale = throwsA(isA<NodeLocStaleSessionException>());
      await expectLater(service.list(scope: scope), stale);
      await expectLater(
        service.setBookmark(postId: 909, bookmarked: true, scope: scope),
        stale,
      );
    }
    expect(adapter.requests, isEmpty);
  });

  test('分页失败保留原游标，重试去重，循环游标或空页终止', () async {
    final controller = list();
    await controller.refresh();
    adapter.respond = (_) => authReply({}, 500);
    await controller.loadMore();
    expect(controller.error, isA<NodeLocApiException>());
    expect(controller.items.single.id, 9);
    adapter.respond = (_) => _page([9, 5], 40);
    await controller.loadMore();
    expect(controller.error, isNull);
    adapter.respond = (_) => _page([4], 70);
    await controller.loadMore();
    await controller.loadMore();
    expect(controller.items.map((item) => item.id), [9, 5, 4]);
    expect(controller.hasMore, isFalse);
    expect(
      adapter.requests.map((request) => request.uri.queryParameters['before']),
      [null, '70', '70', '40'],
    );
    adapter.respond = (_) => _page([], 12);
    await controller.refresh();
    expect(controller.items, isEmpty);
    expect(controller.hasMore, isFalse);
  });

  test('末页仍有收藏但游标为空时保留记录并停止请求', () async {
    final controller = list();
    await controller.refresh();
    adapter.respond = (_) => _page([8]);
    await controller.loadMore();
    expect(controller.items.map((item) => item.id), [9, 8]);
    expect(controller.hasMore, isFalse);
    await controller.loadMore();
    expect(adapter.requests, hasLength(2));
    expect(adapter.requests.last.uri.queryParameters['before'], '70');
  });

  test('翻页期间换号清空旧数据，迟到结果和退出不泄露列表', () async {
    final controller = list();
    await controller.refresh();
    final previous = Completer<ResponseBody>();
    final started = Completer<void>();
    adapter.respond = (_) {
      started.complete();
      return previous.future;
    };
    final pending = controller.loadMore();
    await started.future;
    final loaded = Completer<void>();
    controller.addListener(() {
      if (!controller.isLoading && !loaded.isCompleted) loaded.complete();
    });
    adapter.respond = (_) => _page([2]);
    session.setAccount(userId: 2, bearerToken: 'test-two');
    expect(controller.items, isEmpty);
    previous.complete(_page([3]));
    await pending;
    await loaded.future;
    expect(controller.items.single.id, 2);
    expect(controller.error, isNull);
    session.setAnonymous();
    expect(controller.items, isEmpty);
    expect(controller.requiresLogin, isTrue);
  });

  test('主帖与回复各自写入，连点去重，按所在页回读并保留后续游标', () async {
    final controller = await topic();
    adapter.respond = (_) => _topic(909, true, next: 80);
    await controller.loadMore();
    final posts = controller.detail!.posts;
    final write = Completer<ResponseBody>();
    adapter.respond = (request) => switch (request.method) {
      'PUT' => write.future,
      'DELETE' => ResponseBody.fromString('', 204),
      _ =>
        request.uri.queryParameters['after'] == '60'
            ? _topic(909, false)
            : _topic(901, true),
    };
    final pending = controller.toggleBookmark(posts.first);
    await controller.toggleBookmark(posts.first);
    await controller.toggleBookmark(posts.last);
    expect(controller.bookmarkBusy(901), isTrue);
    expect(controller.detail!.posts.last.viewerBookmarked, isFalse);
    write.complete(ResponseBody.fromString('', 204));
    await pending;
    final writes = adapter.requests.where((request) => request.method != 'GET');
    expect(writes.map((request) => '${request.method} ${request.uri.path}'), [
      'PUT /api/v1/posts/901/bookmark',
      'DELETE /api/v1/posts/909/bookmark',
    ]);
    expect(writes.every((request) => request.data == null), isTrue);
    expect(controller.detail!.posts.map((post) => post.viewerBookmarked), [
      true,
      false,
    ]);
    expect(controller.detail!.nextAfter, 80);
  });

  test('回读失败重试只发 GET，沿服务端游标寻找帖子，采用实际状态', () async {
    final controller = await topic();
    final post = controller.detail!.posts.single;
    adapter.respond = (request) => request.method == 'PUT'
        ? ResponseBody.fromString('', 204)
        : authReply({}, 500);
    await controller.toggleBookmark(post);
    expect(controller.bookmarkUnconfirmed(901), isTrue);
    adapter.respond = (request) => request.uri.queryParameters['after'] == '17'
        ? _topic(901, false)
        : _topic(902, true, next: 17);
    await controller.toggleBookmark(post);
    expect(adapter.requests.map((request) => request.method), [
      'GET',
      'PUT',
      'GET',
      'GET',
      'GET',
    ]);
    expect(controller.detail!.posts.single.viewerBookmarked, isFalse);
    expect(controller.bookmarkError(901), isNull);
    expect(controller.bookmarkUnconfirmed(901), isFalse);
  });

  test('未提供收藏状态时不猜测写入', () async {
    final controller = await topic(null);
    await controller.toggleBookmark(controller.detail!.posts.single);
    expect(adapter.requests, hasLength(1));
  });

  test('翻页重复帖子不能覆盖期间回读的收藏状态', () async {
    final controller = await topic();
    final page = Completer<ResponseBody>();
    adapter.respond = (request) {
      if (request.method == 'PUT') return ResponseBody.fromString('', 204);
      if (request.uri.queryParameters.containsKey('after')) return page.future;
      return _topic(901, true);
    };
    final pending = controller.loadMore();
    await controller.toggleBookmark(controller.detail!.posts.single);
    page.complete(_topic(901, false, next: 80));
    await pending;
    expect(controller.detail!.posts.single.viewerBookmarked, isTrue);
    expect(controller.detail!.nextAfter, 80);
  });

  test('手动刷新等待收藏写入，连续刷新只读取一次最新状态', () async {
    final controller = await topic();
    final write = Completer<ResponseBody>();
    final started = Completer<void>();
    adapter.respond = (request) {
      if (request.method == 'GET') return _topic(901, write.isCompleted);
      started.complete();
      return write.future;
    };
    final pending = controller.toggleBookmark(controller.detail!.posts.single);
    await started.future;
    final first = controller.refresh();
    final latest = controller.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(adapter.requests, hasLength(2));
    write.complete(ResponseBody.fromString('', 204));
    await Future.wait([pending, first, latest]);
    expect(adapter.requests, hasLength(3));
    expect(controller.bookmarkBusy(901), isFalse);
    expect(controller.detail!.posts.single.viewerBookmarked, isTrue);
  });

  test('两笔写入一笔失败，列表等待两笔结束再读取服务端状态', () async {
    final controller = await topic();
    final bookmarks = list();
    adapter.respond = (_) => _topic(909, true);
    await controller.loadMore();
    final posts = controller.detail!.posts;
    final add = Completer<ResponseBody>();
    final remove = Completer<ResponseBody>();
    adapter.respond = (request) => switch (request.method) {
      'PUT' => add.future,
      'DELETE' => remove.future,
      _ =>
        request.uri.path.endsWith('/bookmarks')
            ? _page([1, 9])
            : _topic(901, true),
    };
    final adding = controller.toggleBookmark(posts.first);
    final removing = controller.toggleBookmark(posts.last);
    final refreshed = bookmarks.refresh();
    final detailRefresh = controller.refresh();
    remove.complete(authReply({}, 500));
    await removing;
    expect(bookmarks.isLoading, isTrue);
    expect(controller.isLoading, isTrue);
    add.complete(ResponseBody.fromString('', 204));
    await Future.wait([adding, refreshed, detailRefresh]);
    expect(bookmarks.items.map((item) => item.postId), [901, 909]);
    expect(controller.detail!.posts.single.viewerBookmarked, isTrue);
    expect(adapter.requests, hasLength(6));
  });

  test('等待写入时切换账号，新账号立即加载，旧刷新失效', () async {
    final controller = await topic();
    final bookmarks = list();
    final started = Completer<void>();
    final write = Completer<ResponseBody>();
    adapter.respond = (_) {
      started.complete();
      return write.future;
    };
    final pending = controller.toggleBookmark(controller.detail!.posts.single);
    await started.future;
    final oldDetail = controller.refresh();
    final oldList = bookmarks.refresh();
    final loaded = Completer<void>();
    void checkLoaded() {
      if (!controller.isLoading &&
          !bookmarks.isLoading &&
          !loaded.isCompleted) {
        loaded.complete();
      }
    }

    controller.addListener(checkLoaded);
    bookmarks.addListener(checkLoaded);
    adapter.respond = (request) => request.uri.path.endsWith('/bookmarks')
        ? _page([2])
        : _topic(902, true);
    session.setAccount(userId: 2, bearerToken: 'test-two');
    expect(controller.detail, isNull);
    expect(bookmarks.items, isEmpty);
    await loaded.future;
    write.complete(ResponseBody.fromString('', 204));
    await Future.wait([pending, oldDetail, oldList]);
    expect(controller.detail!.posts.single.id, 902);
    expect(bookmarks.items.single.postId, 902);
    expect(adapter.requests, hasLength(4));
  });

  test('404 保留失败信息，403 刷新详情权限', () async {
    final controller = await topic();
    final post = controller.detail!.posts.single;
    adapter.respond = (_) => authReply({}, 404);
    await controller.toggleBookmark(post);
    expect(
      (controller.bookmarkError(901) as NodeLocApiException).statusCode,
      404,
    );
    adapter.respond = (request) =>
        request.method == 'PUT' ? authReply({}, 403) : _topic(901, false);
    await controller.toggleBookmark(post);
    expect(controller.actionError?.statusCode, 403);
    expect(controller.detail!.posts.single.viewerBookmarked, isFalse);
    expect(controller.bookmarkBusy(901), isFalse);
  });

  test('回读期间换号丢弃旧结果，匿名详情不允许收藏', () async {
    final controller = await topic();
    final read = Completer<ResponseBody>();
    final started = Completer<void>();
    adapter.respond = (request) {
      if (request.method == 'PUT') return ResponseBody.fromString('', 204);
      started.complete();
      return read.future;
    };
    final pending = controller.toggleBookmark(controller.detail!.posts.single);
    await started.future;
    expect(adapter.requests, hasLength(3));
    final loaded = Completer<void>();
    controller.addListener(() {
      if (!controller.isLoading && !loaded.isCompleted) loaded.complete();
    });
    adapter.respond = (_) => _topic(901, false);
    session.setAnonymous();
    expect(controller.detail, isNull);
    read.complete(_topic(901, true));
    await pending;
    await loaded.future;
    expect(controller.bookmarkBusy(901), isFalse);
    expect(controller.bookmarkError(901), isNull);
    expect(controller.detail!.posts.single.viewerBookmarked, isFalse);
    await controller.toggleBookmark(controller.detail!.posts.single);
    expect(adapter.requests, hasLength(4));
  });
}
