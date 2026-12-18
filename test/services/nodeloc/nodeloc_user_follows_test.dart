import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxdo/models/nodeloc_user_follows.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_exception.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_api_transport.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_session.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_site_config.dart';
import 'package:fluxdo/services/nodeloc/nodeloc_user_follows_controller.dart';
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

const _first = '2026-12-14T09:01:50.975537+08:00';
const _second = '2026-11-22T14:57:35.189805+08:00';
const _third = '2026-11-10T00:29:48.290244+08:00';

Map<String, Object> _user(String username, String since) => {
  'username': username,
  'avatar': 'https://static.nodeloc.com/avatar.jpg',
  'since': since,
};

ResponseBody _json(Object value, [int status = 200]) =>
    ResponseBody.fromString(jsonEncode(value), status);

ResponseBody _profile(bool following, {bool blocked = true}) => _json({
  'user': {
    'id': 7,
    'username': 'target',
    'viewer_following': following,
    'viewer_blocked': blocked,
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
  test('真实列表字段、时间偏移和空列表，畸形响应不可伪装为空列表', () {
    final page = NodeLocUserFollowsPage.fromJson({
      'users': [_user('buzhidao10068.second', _first)],
    });
    expect(
      page.users.single.since.toUtc(),
      DateTime.utc(2026, 12, 14, 1, 1, 50, 975, 537),
    );
    expect(page.users.single.sinceCursor, _first);
    expect(
      page.users.single.avatarUrl,
      'https://static.nodeloc.com/avatar.jpg',
    );
    expect(NodeLocUserFollowsPage.fromJson({'users': []}).users, isEmpty);
    for (final value in [
      null,
      {},
      {'users': null},
      {
        'users': [{}],
      },
      {
        'users': [_user('x', 'invalid')],
      },
    ]) {
      expect(
        () => NodeLocUserFollowsPage.fromJson(value),
        throwsFormatException,
      );
    }
  });

  test('关注与取消仅访问原生 follow，编码用户名、使用 204，不访问 block', () async {
    final (session, adapter, service) = _setup(
      (_) async => ResponseBody.fromString('', 204),
    );
    await service.setFollowing('测试+用户?', true, scope: session.scope);
    await service.setFollowing('测试+用户?', false, scope: session.scope);
    expect(adapter.requests.map((r) => r.method), ['PUT', 'DELETE']);
    for (final request in adapter.requests) {
      expect(request.uri.pathSegments, [
        'api',
        'v1',
        'users',
        '测试+用户?',
        'follow',
      ]);
      expect(request.headers['authorization'], 'Bearer account-a');
      expect(request.headers.containsKey('cookie'), isFalse);
      expect(request.data, isNull);
    }
    session.setAnonymous();
    await expectLater(
      service.setFollowing('x', true, scope: session.scope),
      throwsStateError,
    );
    expect(adapter.requests, hasLength(2));
  });

  test('since 原样翻页、边界用户名去重，游标停滞终止', () async {
    final pages = [
      [_user('buzhidao10068.second', _first), _user('Leyanshi', _second)],
      [_user('Leyanshi', _second), _user('Shiny_Ryo', _third)],
      [_user('Leyanshi', _second), _user('Shiny_Ryo', _third)],
    ];
    final (_, adapter, service) = _setup(
      (_) async => _json({'users': pages.removeAt(0)}),
    );
    final controller = NodeLocUserFollowsController(
      service,
      '测试?',
      NodeLocUserFollowKind.followers,
      limit: 2,
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(controller.hasMore, isTrue);
    await controller.loadMore();
    expect(controller.items.map((u) => u.username), [
      'buzhidao10068.second',
      'Leyanshi',
      'Shiny_Ryo',
    ]);
    expect(adapter.requests.last.uri.queryParameters, {
      'before': _second,
      'limit': '2',
    });
    expect(adapter.requests.last.uri.pathSegments, [
      'api',
      'v1',
      'users',
      '测试?',
      'followers',
    ]);
    await controller.loadMore();
    expect(controller.hasMore, isFalse);
    await controller.loadMore();
    expect(adapter.requests, hasLength(3));
  });

  for (final short in [true, false]) {
    test('短页或空页结束：$short', () async {
      var calls = 0;
      final (_, adapter, service) = _setup((_) async {
        calls++;
        return _json({
          'users': calls == 1
              ? [_user('a', _first), _user('b', _second)]
              : short
              ? [_user('c', _third)]
              : [],
        });
      });
      final controller = NodeLocUserFollowsController(
        service,
        'target',
        NodeLocUserFollowKind.following,
        limit: 2,
      );
      addTearDown(controller.dispose);
      await controller.refresh();
      await controller.loadMore();
      expect(controller.hasMore, isFalse);
      expect(controller.items, hasLength(short ? 3 : 2));
      expect(adapter.requests.last.uri.path, '/api/v1/users/target/following');
    });
  }

  for (final status in [401, 403]) {
    test('列表 $status 拒绝清空旧条目，不伪装成空页', () async {
      var calls = 0;
      final (_, _, service) = _setup(
        (_) async => ++calls == 1
            ? _json({
                'users': [_user('a', _first)],
              })
            : _json({
                'error': {'code': 'denied', 'message': '拒绝访问'},
              }, status),
      );
      final controller = NodeLocUserFollowsController(
        service,
        'target',
        NodeLocUserFollowKind.followers,
        limit: 1,
      );
      addTearDown(controller.dispose);
      await controller.refresh();
      await controller.loadMore();
      expect(controller.items, isEmpty);
      expect(controller.hasPage, isFalse);
      expect(controller.hasMore, isFalse);
      expect((controller.error as NodeLocApiException).statusCode, status);
    });
  }

  test('关注和取消后 GET 回读，取消不解除屏蔽', () async {
    var following = false;
    final (_, adapter, service) = _setup((request) async {
      if (request.method == 'GET') return _profile(following);
      following = request.method == 'PUT';
      return ResponseBody.fromString('', 204);
    });
    final controller = NodeLocUserProfileController(service, 'target');
    addTearDown(controller.dispose);
    await controller.refresh();
    await controller.toggleFollow();
    expect(controller.profile?.viewerFollowing, isTrue);
    await controller.toggleFollow();
    expect(controller.profile?.viewerFollowing, isFalse);
    expect(controller.profile?.viewerBlocked, isTrue);
    expect(adapter.requests.map((r) => r.method), [
      'GET',
      'PUT',
      'GET',
      'DELETE',
      'GET',
    ]);
    expect(adapter.requests.any((r) => r.uri.path.endsWith('/block')), isFalse);
  });

  test('写入失败保留状态，回读失败只刷新不重放写入', () async {
    var mode = 0;
    final (_, adapter, service) = _setup((r) async {
      if (mode == 0) return _profile(false);
      if (mode == 1 || r.method == 'GET') {
        return _json({
          'error': {'code': 'failed', 'message': '失败'},
        }, 500);
      }
      return ResponseBody.fromString('', 204);
    });
    final controller = NodeLocUserProfileController(service, 'target');
    addTearDown(controller.dispose);
    await controller.refresh();
    mode = 1;
    await controller.toggleFollow();
    expect(controller.profile?.viewerFollowing, isFalse);
    expect(controller.followError, isNotNull);
    mode = 2;
    await controller.toggleFollow();
    expect(controller.profile, isNull);
    expect(controller.canChangeFollow, isFalse);
    mode = 0;
    await controller.refresh();
    expect(adapter.requests.map((r) => r.method), [
      'GET',
      'PUT',
      'PUT',
      'GET',
      'GET',
    ]);
  });

  test('回读状态不一致时使用服务端结果并报告错误', () async {
    final (_, _, service) = _setup(
      (r) async => r.method == 'GET'
          ? _profile(false)
          : ResponseBody.fromString('', 204),
    );
    final controller = NodeLocUserProfileController(service, 'target');
    addTearDown(controller.dispose);
    await controller.refresh();
    await controller.toggleFollow();
    expect(controller.profile?.viewerFollowing, isFalse);
    expect(controller.followError, isFormatException);
    expect(controller.changingFollow, isFalse);
  });

  test('关注和列表限流期间禁止重复请求，冷却后允许重试', () async {
    final (_, adapter, service) = _setup((r) async {
      if (r.uri.path.endsWith('/target')) return _profile(false);
      return ResponseBody.fromString(
        jsonEncode({
          'error': {'code': 'rate_limited', 'message': '请求过于频繁'},
        }),
        429,
        headers: {
          'retry-after': ['1'],
        },
      );
    });
    final profile = NodeLocUserProfileController(service, 'target');
    final list = NodeLocUserFollowsController(
      service,
      'target',
      NodeLocUserFollowKind.followers,
    );
    addTearDown(profile.dispose);
    addTearDown(list.dispose);
    await profile.refresh();
    await profile.toggleFollow();
    await list.refresh();
    expect(profile.canChangeFollow, isFalse);
    expect(list.rateLimited, isTrue);
    expect((profile.followError as NodeLocApiException).statusCode, 429);
    expect((list.error as NodeLocApiException).statusCode, 429);
    await profile.toggleFollow();
    await list.refresh();
    expect(adapter.requests, hasLength(3));
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(profile.canChangeFollow, isTrue);
    expect(list.rateLimited, isFalse);
    await profile.toggleFollow();
    await list.refresh();
    expect(adapter.requests, hasLength(5));
  });

  test('换号同步清空列表，旧分页迟到不能覆盖新账号', () async {
    var calls = 0;
    final started = Completer<void>();
    final pending = Completer<ResponseBody>();
    final (session, _, service) = _setup((_) async {
      calls++;
      if (calls == 2) {
        started.complete();
        return pending.future;
      }
      return _json({
        'users': calls == 1 ? [_user('old', _first)] : [],
      });
    });
    final controller = NodeLocUserFollowsController(
      service,
      'target',
      NodeLocUserFollowKind.followers,
      limit: 1,
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    final old = controller.loadMore();
    await started.future;
    final loaded = Completer<void>();
    controller.addListener(() {
      if (!controller.busy && !loaded.isCompleted) loaded.complete();
    });
    session.setAccount(userId: 2, bearerToken: 'account-b');
    expect(controller.items, isEmpty);
    await loaded.future;
    pending.complete(
      _json({
        'users': [_user('late', _second)],
      }),
    );
    await old;
    expect(controller.items, isEmpty);
  });

  test('写入中防重复，换号后丢弃旧写入且不回读旧资料', () async {
    final started = Completer<void>();
    final pending = Completer<ResponseBody>();
    final (session, adapter, service) = _setup((r) async {
      if (r.method == 'GET') return _profile(false, blocked: false);
      started.complete();
      return pending.future;
    });
    final controller = NodeLocUserProfileController(service, 'target');
    addTearDown(controller.dispose);
    await controller.refresh();
    final change = controller.toggleFollow();
    await started.future;
    await controller.toggleFollow();
    expect(adapter.requests, hasLength(2));
    final loaded = Completer<void>();
    controller.addListener(() {
      if (!controller.isLoading && !loaded.isCompleted) loaded.complete();
    });
    session.setAccount(userId: 2, bearerToken: 'account-b');
    expect(controller.profile, isNull);
    expect(controller.followError, isNull);
    await loaded.future;
    pending.complete(ResponseBody.fromString('', 204));
    await change;
    expect(controller.profile?.viewerFollowing, isFalse);
    expect(controller.profile?.viewerBlocked, isFalse);
    expect(adapter.requests, hasLength(3));
  });
}
