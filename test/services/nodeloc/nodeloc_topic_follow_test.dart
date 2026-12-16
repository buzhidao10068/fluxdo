import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_topic.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_topic_detail_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_topic_detail_service.dart';

import 'nodeloc_auth_test.dart' show AuthAdapter, authReply;

ResponseBody _page({Object? level = 'normal', int? next, int number = 1}) =>
    authReply({
      'topic': {'id': 118875, 'notification_level': level},
      'permissions': {'reply': true},
      'posts': [
        {'id': 100 + number, 'post_number': number, 'html': '<p>测试</p>'},
      ],
      'next_after': next,
    });

void main() {
  late NodeLocSession session;
  late AuthAdapter adapter;
  late NodeLocTopicDetailController controller;

  setUp(() {
    session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 1, bearerToken: 'test-reader');
    adapter = AuthAdapter((_) => _page(next: 1));
    final transport = NodeLocApiTransport(
      acceptLanguage: 'zh',
      session: session,
      adapter: adapter,
    );
    controller = NodeLocTopicDetailController(
      NodeLocTopicDetailService(transport),
      118875,
    );
    addTearDown(session.dispose);
    addTearDown(transport.close);
    addTearDown(controller.dispose);
  });

  test('只解析四种字符串，缺失保持未知，不兼容数字通知等级', () {
    for (final level in NodeLocTopicFollowLevel.values) {
      expect(
        NodeLocTopic.fromJson({'id': 1, 'notification_level': level.name})
            .followLevel,
        level,
      );
    }
    expect(NodeLocTopic.fromJson({'id': 1}).followLevel, isNull);
    for (final invalid in [0, 1, 2, 3, 'ignored', 'Watching', true]) {
      expect(
        () => NodeLocTopic.fromJson({'id': 1, 'notification_level': invalid}),
        throwsFormatException,
      );
    }
  });

  test('四态 PUT 返回空体后回读确认，保留已加载楼层和分页', () async {
    await controller.refresh();
    var actual = 'normal';
    adapter.respond = (request) {
      if (request.method == 'PUT') {
        actual = jsonDecode(request.data as String)['level'] as String;
        return ResponseBody.fromString('', 204);
      }
      return _page(level: actual, number: 9);
    };
    for (final level in NodeLocTopicFollowLevel.values) {
      await controller.setFollowLevel(level);
      expect(controller.detail!.topic.followLevel, level);
      expect(controller.detail!.posts.single.postNumber, 1);
      expect(controller.detail!.nextAfter, 1);
      expect(controller.followError, isNull);
      expect(controller.canSetFollow, isTrue);
    }
    final writes = adapter.requests.where((r) => r.method == 'PUT').toList();
    expect(
      writes.map((r) => r.uri.path),
      everyElement('/api/v1/topics/118875/follow'),
    );
    expect(writes.map((r) => jsonDecode(r.data as String)), [
      for (final level in NodeLocTopicFollowLevel.values) {'level': level.name},
    ]);
    expect(adapter.requests.map((r) => r.method), [
      'GET',
      'PUT',
      'GET',
      'PUT',
      'GET',
      'PUT',
      'GET',
      'PUT',
      'GET',
    ]);
  });

  test('回读实际值优先于提交值', () async {
    await controller.refresh();
    adapter.respond = (r) => r.method == 'PUT'
        ? ResponseBody.fromString('', 204)
        : _page(level: 'tracking');
    await controller.setFollowLevel(NodeLocTopicFollowLevel.watching);
    expect(
      controller.detail!.topic.followLevel,
      NodeLocTopicFollowLevel.tracking,
    );
  });

  for (final failure in ['missing', 'read', 'status', 'locked']) {
    test('$failure 保留旧状态并阻止刷新前重复写入', () async {
      await controller.refresh();
      adapter.respond = (r) {
        if (r.method == 'PUT') {
          if (failure == 'status') return authReply({}, 200);
          if (failure == 'locked') {
            return authReply({
              'error': {'code': 'topic_closed'},
            }, 409);
          }
          return ResponseBody.fromString('', 204);
        }
        return failure == 'read' ? authReply({}, 503) : _page(level: null);
      };
      await controller.setFollowLevel(NodeLocTopicFollowLevel.muted);
      expect(
        controller.detail!.topic.followLevel,
        NodeLocTopicFollowLevel.normal,
      );
      expect(controller.followError, isNotNull);
      if (failure == 'locked') {
        expect(
          (controller.followError as NodeLocApiException).code,
          'topic_closed',
        );
      }
      expect(controller.canSetFollow, isFalse);
      await controller.setFollowLevel(NodeLocTopicFollowLevel.tracking);
      expect(adapter.requests.where((r) => r.method == 'PUT'), hasLength(1));
      adapter.respond = (_) => _page();
      await controller.refresh();
      expect(controller.followError, isNull);
      expect(controller.canSetFollow, isTrue);
    });
  }

  for (final status in [401, 403]) {
    test('$status 刷新权限，禁止继续关注，拒绝原因只在公共错误中呈现', () async {
      await controller.refresh();
      adapter.respond = (r) => r.method == 'GET'
          ? _page()
          : authReply({
              'error': {'code': 'denied'},
            }, status);
      await controller.setFollowLevel(NodeLocTopicFollowLevel.watching);
      expect(controller.actionError?.statusCode, status);
      expect(controller.followError, isNull);
      expect(controller.canSetFollow, isFalse);
      await controller.setFollowLevel(NodeLocTopicFollowLevel.muted);
      expect(adapter.requests.map((r) => r.method), ['GET', 'PUT', 'GET']);
    });
  }

  test('关注互斥；定位楼层等待回读，再读取分页的新关注状态', () async {
    await controller.refresh();
    final pending = Completer<ResponseBody>();
    final started = Completer<void>();
    adapter.respond = (r) {
      if (r.method == 'PUT') {
        started.complete();
        return pending.future;
      }
      return _page(
        level: 'watching',
        number: r.queryParameters.containsKey('after') ? 2 : 1,
      );
    };
    final writing = controller.setFollowLevel(NodeLocTopicFollowLevel.watching);
    await started.future;
    await controller.setFollowLevel(NodeLocTopicFollowLevel.muted);
    final locating = controller.locatePost(2);
    expect(adapter.requests, hasLength(2));
    expect(controller.followBusy, isTrue);
    expect(
      controller.detail!.topic.followLevel,
      NodeLocTopicFollowLevel.normal,
    );
    pending.complete(ResponseBody.fromString('', 204));
    await writing;
    expect(await locating, NodeLocPostLocation.found);
    expect(
      controller.detail!.topic.followLevel,
      NodeLocTopicFollowLevel.watching,
    );
    expect(controller.detail!.posts, hasLength(2));
    expect(adapter.requests.map((r) => r.method), ['GET', 'PUT', 'GET', 'GET']);
  });

  test('翻页期间不能关注；主动刷新等待已发出的写请求', () async {
    await controller.refresh();
    final page = Completer<ResponseBody>();
    adapter.respond = (_) => page.future;
    final loading = controller.loadMore();
    expect(controller.canSetFollow, isFalse);
    await controller.setFollowLevel(NodeLocTopicFollowLevel.watching);
    page.complete(_page());
    await loading;
    final write = Completer<ResponseBody>();
    final started = Completer<void>();
    adapter.respond = (r) {
      if (r.method == 'PUT') {
        started.complete();
        return write.future;
      }
      return _page(level: 'muted');
    };
    final writing = controller.setFollowLevel(NodeLocTopicFollowLevel.muted);
    await started.future;
    final refreshing = controller.refresh();
    expect(controller.detail, isNull);
    expect(adapter.requests, hasLength(3));
    write.complete(ResponseBody.fromString('', 204));
    await writing;
    await refreshing;
    expect(controller.detail!.topic.followLevel, NodeLocTopicFollowLevel.muted);
    expect(adapter.requests.map((r) => r.method), ['GET', 'GET', 'PUT', 'GET']);
  });

  test('退出撤销旧会话写入，游客不发关注请求', () async {
    await controller.refresh();
    final pending = Completer<ResponseBody>();
    final started = Completer<void>();
    final loaded = Completer<void>();
    adapter.respond = (r) {
      if (r.method == 'GET') return _page();
      started.complete();
      return pending.future;
    };
    controller.addListener(() {
      if (!controller.signedIn &&
          !controller.isLoading &&
          !loaded.isCompleted) {
        loaded.complete();
      }
    });
    final writing = controller.setFollowLevel(NodeLocTopicFollowLevel.watching);
    await started.future;
    session.setAnonymous();
    pending.complete(ResponseBody.fromString('', 204));
    await writing;
    await loaded.future;
    expect(controller.followBusy, isFalse);
    expect(controller.followError, isNull);
    expect(
      controller.detail!.topic.followLevel,
      NodeLocTopicFollowLevel.normal,
    );
    expect(controller.canSetFollow, isFalse);
    await controller.setFollowLevel(NodeLocTopicFollowLevel.muted);
    expect(adapter.requests.map((r) => r.method), ['GET', 'PUT', 'GET']);
  });
}
