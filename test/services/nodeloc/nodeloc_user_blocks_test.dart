import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_topic_detail_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_topic_detail_service.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_user_profile_controller.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_users_service.dart';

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

ResponseBody _json(Object value, [int status = 200]) =>
    ResponseBody.fromString(jsonEncode(value), status);
ResponseBody _empty() => ResponseBody.fromString('', 204);
ResponseBody _profile(bool? blocked, {bool following = true, int id = 7}) =>
    _json({
      'user': {
        'id': id,
        'username': 'target',
        'viewer_blocked': blocked,
        'viewer_following': following,
        'follower_count': following ? 1 : 0,
      },
    });

(NodeLocSession, _Adapter, NodeLocUsersService) _setup(
  Future<ResponseBody> Function(RequestOptions) respond,
) {
  final session = NodeLocSession(NodeLocSiteConfig.production)
    ..setAccount(userId: 1, bearerToken: 'account-a');
  final adapter = _Adapter(respond);
  final transport = NodeLocApiTransport(
    acceptLanguage: 'zh',
    session: session,
    adapter: adapter,
  );
  addTearDown(session.dispose);
  addTearDown(transport.close);
  return (session, adapter, NodeLocUsersService(transport));
}

void main() {
  test('屏蔽和解除成功后详情自动回读服务端折叠标记', () async {
    final session = NodeLocSession(NodeLocSiteConfig.production)
      ..setAccount(userId: 1, bearerToken: 'account-a');
    var blocked = false;
    final adapter = _Adapter((request) async {
      if (request.uri.path.endsWith('/block')) {
        blocked = request.method == 'PUT';
        return _empty();
      }
      return _json({
        'topic': {'id': 10},
        'posts': [
          {
            'id': 101,
            'post_number': 1,
            'html': '<p>正文</p>',
            'author_blocked': blocked,
          },
        ],
      });
    });
    final transport = NodeLocApiTransport(
      acceptLanguage: 'zh',
      session: session,
      adapter: adapter,
    );
    final controller = NodeLocTopicDetailController(
      NodeLocTopicDetailService(transport),
      10,
    );
    addTearDown(session.dispose);
    addTearDown(transport.close);
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(controller.detail!.posts.single.authorBlocked, isFalse);
    final users = NodeLocUsersService(transport);
    for (final value in [true, false]) {
      final refreshed = Completer<void>();
      void onChanged() {
        if (!controller.isLoading && !refreshed.isCompleted) {
          refreshed.complete();
        }
      }

      controller.addListener(onChanged);
      final previousIdentity = controller.identity;
      await users.setBlocked('target', value, scope: session.scope);
      await refreshed.future;
      controller.removeListener(onChanged);
      expect(controller.error, isNull);
      expect(controller.identity, isNot(same(previousIdentity)));
      expect(controller.detail!.posts.single.authorBlocked, value);
    }
    expect(adapter.requests.map((r) => r.method), [
      'GET',
      'PUT',
      'GET',
      'DELETE',
      'GET',
    ]);
  });

  test('屏蔽与解除仅使用原生 block、编码用户名、Bearer 和无请求体的 204', () async {
    final (session, adapter, service) = _setup((_) async => _empty());
    var blockChanges = 0;
    session.userBlockChanges.addListener(() => blockChanges++);
    for (final blocked in [true, false]) {
      await service.setBlocked('测试+用户?', blocked, scope: session.scope);
    }
    expect(blockChanges, 2);
    expect(adapter.requests.map((r) => r.method), ['PUT', 'DELETE']);
    for (final r in adapter.requests) {
      expect(r.uri.pathSegments, ['api', 'v1', 'users', '测试+用户?', 'block']);
      expect(r.headers['authorization'], 'Bearer account-a');
      expect(r.headers.containsKey('cookie'), isFalse);
      expect(r.data, isNull);
    }
    await expectLater(
      service.setBlocked(' ', true, scope: session.scope),
      throwsArgumentError,
    );
    session.setAnonymous();
    await expectLater(
      service.setBlocked('target', true, scope: session.scope),
      throwsStateError,
    );
    expect(blockChanges, 2);
    expect(adapter.requests, hasLength(2));
  });

  for (final changesFollowing in [true, false]) {
    test('屏蔽与解除均完整回读，关注状态由服务端决定：$changesFollowing', () async {
      var blocked = false;
      final (session, adapter, service) = _setup((r) async {
        if (r.method == 'GET') {
          return _profile(blocked, following: !changesFollowing || !blocked);
        }
        blocked = r.method == 'PUT';
        return _empty();
      });
      final c = NodeLocUserProfileController(service, 'target');
      var blockChanges = 0;
      session.userBlockChanges.addListener(() => blockChanges++);
      addTearDown(c.dispose);
      await c.refresh();
      await c.toggleBlock();
      expect(c.profile?.viewerBlocked, isTrue);
      expect(c.profile?.viewerFollowing, !changesFollowing);
      expect(c.profile?.followerCount, changesFollowing ? 0 : 1);
      await c.toggleBlock();
      expect(c.profile?.viewerBlocked, isFalse);
      expect(c.blockError, isNull);
      expect(blockChanges, 2);
      expect(adapter.requests.map((r) => r.method), [
        'GET',
        'PUT',
        'GET',
        'DELETE',
        'GET',
      ]);
      expect(
        adapter.requests.any((r) => r.uri.path.endsWith('/follow')),
        isFalse,
      );
    });
  }

  for (final status in [401, 403, 422, 500]) {
    test('拒绝、自我屏蔽等 $status 错误保留服务端说明和旧状态', () async {
      final (session, adapter, service) = _setup(
        (r) async => r.method == 'GET'
            ? _profile(false)
            : _json({
                'error': {'code': 'rejected', 'message': '服务端具体拒绝原因'},
              }, status),
      );
      final c = NodeLocUserProfileController(service, 'target');
      var blockChanges = 0;
      session.userBlockChanges.addListener(() => blockChanges++);
      addTearDown(c.dispose);
      await c.refresh();
      await c.toggleBlock();
      expect(c.profile?.viewerBlocked, isFalse);
      expect((c.blockError as NodeLocApiException).message, '服务端具体拒绝原因');
      expect(c.changingBlock, isFalse);
      expect(adapter.requests, hasLength(2));
      expect(blockChanges, 0);
    });
  }

  for (final (id, blocked) in [(1, false), (7, null)]) {
    test('本人或缺少关系字段不能屏蔽：$id / $blocked', () async {
      final (session, adapter, service) = _setup(
        (_) async => _profile(blocked, id: id),
      );
      final c = NodeLocUserProfileController(service, 'target');
      var blockChanges = 0;
      session.userBlockChanges.addListener(() => blockChanges++);
      addTearDown(c.dispose);
      await c.refresh();
      expect(c.canChangeBlock, isFalse);
      await c.toggleBlock();
      expect(adapter.requests, hasLength(1));
      expect(blockChanges, 0);
    });
  }

  test('写成功但回读失败只提供刷新，不重放写入', () async {
    var reads = 0;
    final (session, adapter, service) = _setup((r) async {
      if (r.method != 'GET') return _empty();
      return ++reads == 2 ? _json({}, 503) : _profile(reads > 1);
    });
    final c = NodeLocUserProfileController(service, 'target');
    var blockChanges = 0;
    session.userBlockChanges.addListener(() => blockChanges++);
    addTearDown(c.dispose);
    await c.refresh();
    await c.toggleBlock();
    expect(c.profile, isNull);
    expect(c.blockReadbackPending, isTrue);
    expect(blockChanges, 1);
    expect(c.canChangeBlock, isFalse);
    await c.toggleBlock();
    await c.refresh();
    expect(c.profile?.viewerBlocked, isTrue);
    expect(c.blockReadbackPending, isFalse);
    expect(adapter.requests.map((r) => r.method), ['GET', 'PUT', 'GET', 'GET']);
  });

  test('回读不一致采用服务端状态并提示', () async {
    final (_, _, service) = _setup(
      (r) async => r.method == 'GET' ? _profile(false) : _empty(),
    );
    final c = NodeLocUserProfileController(service, 'target');
    addTearDown(c.dispose);
    await c.refresh();
    await c.toggleBlock();
    expect(c.profile?.viewerBlocked, isFalse);
    expect(c.blockError, isFormatException);
  });

  test('429 冷却期间不重复写入，冷却后可重试', () async {
    final (_, adapter, service) = _setup(
      (r) async => r.method == 'GET'
          ? _profile(false)
          : ResponseBody.fromString(
              jsonEncode({
                'error': {'code': 'rate_limited'},
              }),
              429,
              headers: {
                'retry-after': ['1'],
              },
            ),
    );
    final c = NodeLocUserProfileController(service, 'target');
    addTearDown(c.dispose);
    await c.refresh();
    await c.toggleBlock();
    expect(c.canChangeBlock, isFalse);
    await c.toggleBlock();
    expect(adapter.requests, hasLength(2));
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(c.canChangeBlock, isTrue);
  });

  for (final followFirst in [false, true]) {
    test('关注与屏蔽互斥且防刷新覆盖：$followFirst', () async {
      final started = Completer<void>();
      final pending = Completer<ResponseBody>();
      final (_, adapter, service) = _setup((r) async {
        if (r.method == 'GET') return _profile(false);
        started.complete();
        return pending.future;
      });
      final c = NodeLocUserProfileController(service, 'target');
      addTearDown(c.dispose);
      await c.refresh();
      final change = followFirst ? c.toggleFollow() : c.toggleBlock();
      await started.future;
      expect(c.canChangeFollow, isFalse);
      expect(c.canChangeBlock, isFalse);
      await c.toggleBlock();
      await c.toggleFollow();
      await c.refresh();
      expect(adapter.requests, hasLength(2));
      pending.complete(_empty());
      await change;
      expect(c.changingRelation, isFalse);
    });
  }

  for (final duringReadback in [false, true]) {
    test('换号后丢弃旧屏蔽写入或回读：$duringReadback', () async {
      final started = Completer<void>();
      final pending = Completer<ResponseBody>();
      var reads = 0;
      final (session, adapter, service) = _setup((r) async {
        if (r.method == 'GET') {
          reads++;
          if (!duringReadback || reads != 2) return _profile(false);
        } else if (duringReadback) {
          return _empty();
        }
        started.complete();
        return pending.future;
      });
      final c = NodeLocUserProfileController(service, 'target');
      var blockChanges = 0;
      session.userBlockChanges.addListener(() => blockChanges++);
      addTearDown(c.dispose);
      await c.refresh();
      final change = c.toggleBlock();
      await started.future;
      final loaded = Completer<void>();
      c.addListener(() {
        if (!c.isLoading && !loaded.isCompleted) loaded.complete();
      });
      session.setAccount(userId: 2, bearerToken: 'account-b');
      expect(c.profile, isNull);
      expect(c.blockError, isNull);
      await loaded.future;
      pending.complete(duringReadback ? _profile(true) : _empty());
      await change;
      expect(c.profile?.viewerBlocked, isFalse);
      expect(c.blockReadbackPending, isFalse);
      expect(adapter.requests, hasLength(duringReadback ? 4 : 3));
      expect(blockChanges, duringReadback ? 1 : 0);
    });
  }

  test('销毁控制器后丢弃迟到写入', () async {
    final started = Completer<void>();
    final pending = Completer<ResponseBody>();
    final (_, adapter, service) = _setup((r) async {
      if (r.method == 'GET') return _profile(false);
      started.complete();
      return pending.future;
    });
    final c = NodeLocUserProfileController(service, 'target');
    await c.refresh();
    final change = c.toggleBlock();
    await started.future;
    c.dispose();
    pending.complete(_empty());
    await change;
    expect(adapter.requests, hasLength(2));
  });
}
